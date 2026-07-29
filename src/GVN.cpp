// Common Subexpression Elimination.

#include "DFA.cpp"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/PassManager.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Passes/PassPlugin.h"

#include <algorithm>
#include <iterator>
#include <llvm-19/llvm/IR/CFG.h>
#include <llvm-19/llvm/Support/raw_ostream.h>
#include <map>
#include <queue>
#include <set>
#include <unordered_map>

using namespace llvm;

namespace {
bool isCSECandidate(Instruction *I) {
  if (I->getType()->isVoidTy())
    return false; // must produce a value
  if (I->mayReadFromMemory())
    return false; // result depends on memory, not just operands
  if (I->mayHaveSideEffects())
    return false; // writes, volatile, may-throw, may-not-return
  if (I->isTerminator())
    return false;
  if (isa<PHINode>(I))
    return false; // value depends on incoming edge, not operands
  if (isa<AllocaInst>(I))
    return false; // identity matters: each alloca is distinct
  if (I->isEHPad())
    return false;
  return true;
}
struct Expression {
  const Value *Dst;
  unsigned Opcode;
  const Type *Ty;
  SmallVector<Value *, 4> Args;

  Expression(const Instruction &I) {
    this->Dst = &I;
    this->Opcode = I.getOpcode();
    this->Ty = I.getType();
    for (auto &Arg : I.operands()) {
      this->Args.push_back(Arg.get());
    }
  }

  bool operator<(const Expression &O) const {
    if (this->Opcode != O.Opcode)
      return this->Opcode < O.Opcode;
    if (this->Ty != O.Ty)
      return this->Ty < O.Ty;
    return std::lexicographical_compare(this->Args.begin(), this->Args.end(),
                                        O.Args.begin(), O.Args.end());
  }

  bool operator==(const Expression &O) const {
    if (this->Opcode != O.Opcode || this->Ty != O.Ty ||
        this->Args.size() != O.Args.size()) {
      return false;
    }
    for (uint32_t I = 0; I != Args.size(); ++I) {
      if (this->Args[I] != O.Args[I]) {
        return false;
      }
    }
    return true;
  }

  void print(raw_ostream &OS) const { OS << *Dst; }
};

raw_ostream &operator<<(raw_ostream &OS, const Expression &E) {
  E.print(OS);
  return OS;
}
void printSet(std::unordered_map<BasicBlock *, std::set<Expression>> ExprMap) {
  for (auto [BB, Exprs] : ExprMap) {
    llvm::errs() << BB->getName() << ": (";
    for (auto &Expr : Exprs) {
      llvm::errs() << Expr << ",";
    }
    llvm::errs() << ")\n";
  }
}
// This method implements what the pass does
std::unordered_map<BasicBlock *, std::set<Expression>> DFARunner(Function &F) {
  // 1. Figure out the thing I need to know at the entry and exit.
  std::unordered_map<BasicBlock *, std::set<Expression>> Gen;
  std::unordered_map<BasicBlock *, std::set<Expression>> Kill;
  std::set<Expression> Universe;

  // Generate GEN and KILL sets for the transfer function.
  std::set<Expression> AvailableExprs;
  for (auto &BB : F) {
    for (auto &Inst : BB) {
      if (!isCSECandidate(&Inst)) {
        continue;
      }

      Gen[&BB].insert(Expression(Inst));
      Universe.insert(Expression(Inst));
    }
  }

  // Transfer function: OUT[B] = GEN[B] U (IN[B] - KILL[B])
  // TODO: Make this accept two arguments. The caller should be responsible for
  // generating the in set.
  auto transfer = [&](std::set<Expression> InSet, BasicBlock *BB) {
    std::set<Expression> SetDiff;
    std::set_difference(InSet.begin(), InSet.end(), Kill[BB].begin(),
                        Kill[BB].end(),
                        std::inserter(SetDiff, SetDiff.begin()));
    std::set<Expression> OutB;
    std::set_union(Gen[BB].begin(), Gen[BB].end(), SetDiff.begin(),
                   SetDiff.end(), std::inserter(OutB, OutB.begin()));
    return OutB;
  };

  // Meet function: IN[B] = Intersection OUT[P] for all P in Predecessors(B)
  auto meet = [&](std::vector<std::set<Expression>> OutSets) {
    auto InB = Universe;
    for (auto OutSet : OutSets) {
      std::set<Expression> Tmp;
      std::set_intersection(OutSet.begin(), OutSet.end(), InB.begin(),
                            InB.end(), std::inserter(Tmp, Tmp.begin()));
      InB = Tmp;
    }
    return InB;
  };

  // Initializing a DFA where a 'Fact' (or a data attached to a program point),
  // is a set of Expressions.
  DFA<std::set<Expression>> AvailableExpressionsDFA(F, meet, transfer, {},
                                                    Universe, {}, Universe);
  AvailableExpressionsDFA.initializeAndRun();
  
  
  printSet(AvailableExpressionsDFA.getInSets());
  return AvailableExpressionsDFA.getInSets();
}



bool CSE(Function &F, std::unordered_map<BasicBlock *, std::set<Expression>> In,
         FunctionAnalysisManager &FAM) {
  bool Changed = false;
  // 1. Compute Expr -> Set<Value>
  std::map<Expression, std::set<Value *>> Definitions;
  for (auto &BB : F) {
    for (auto &I : BB) {
      if (I.isTerminator() || I.mayHaveSideEffects() ||
          I.mayReadOrWriteMemory()) {
        continue;
      }
      Definitions[Expression(I)].insert(&I);
    }
  }
  DominatorTree &DT = FAM.getResult<DominatorTreeAnalysis>(F);
  // 2. Rewrite. Implement rewrite. i. In each BasicBlock, check for
  // available expressions, ii. Check for possibility (in
  // AvailableExpressions) and legality (does def dominate the use)
  for (auto &BB : F) {
    std::set<Expression> AvailableExpressions = In[&BB];
    for (auto &I : BB) {
      if (!isCSECandidate(&I)) {
        continue;
      }
      // Attempt the rewrite
      // Check for whether expression is available
      Expression ExprI = Expression(I);
      if (AvailableExpressions.find(ExprI) != AvailableExpressions.end()) {
        for (auto Def : Definitions[ExprI]) {
          if (DT.dominates(Def, &I)) {
            I.replaceAllUsesWith(Def);
            Changed = true;
            break;
          }
        }
      }

      // Update AvailableExpressions set
      AvailableExpressions.insert(I);
    }
  }

  return Changed;
}

bool visitor(Function &F, FunctionAnalysisManager &FAM) {
  std::unordered_map<BasicBlock *, std::set<Expression>> In = DFARunner(F);
  bool Changed = CSE(F, In, FAM);
  return Changed;
}

// New PM implementation
struct MyGVN : PassInfoMixin<MyGVN> {
  // Main entry point, takes IR unit to run the pass on (&F) and the
  // corresponding pass manager (to be queried if need be)
  PreservedAnalyses run(Function &F, FunctionAnalysisManager &FAM) {
    bool Changed = visitor(F, FAM);
    if (Changed) {
      return PreservedAnalyses::none();
    } else {
      return PreservedAnalyses::all();
    }
  }

  // Without isRequired returning true, this pass will be skipped for functions
  // decorated with the optnone LLVM attribute. Note that clang -O0 decorates
  // all functions with optnone.
  static bool isRequired() { return true; }
};
} // namespace

//-----------------------------------------------------------------------------
// New PM Registration
//-----------------------------------------------------------------------------
llvm::PassPluginLibraryInfo getMyGVNPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "MyGVN", LLVM_VERSION_STRING,
          [](PassBuilder &PB) {
            PB.registerPipelineParsingCallback(
                [](StringRef Name, FunctionPassManager &FPM,
                   ArrayRef<PassBuilder::PipelineElement>) {
                  if (Name == "my-gvn") {
                    FPM.addPass(MyGVN());
                    return true;
                  }
                  return false;
                });
            // Run automatically when clang/opt build a default pipeline (e.g.
            // -O0), so `clang -O0 -fpass-plugin=libMyGVN.so` actually invokes
            // the pass. PipelineStart reliably fires even at -O0.
            PB.registerPipelineStartEPCallback(
                [](ModulePassManager &MPM, OptimizationLevel) {
                  MPM.addPass(createModuleToFunctionPassAdaptor(MyGVN()));
                });
          }};
}

// This is the core interface for pass plugins. It guarantees that 'opt' will
// be able to recognize gvn when added to the pass pipeline on the
// command line, i.e. via '-passes=my-gvn'
extern "C" LLVM_ATTRIBUTE_WEAK ::llvm::PassPluginLibraryInfo
llvmGetPassPluginInfo() {
  return getMyGVNPluginInfo();
}
