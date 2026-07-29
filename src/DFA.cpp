// This is the file that has all my DFA utilities

#include "llvm/IR/PassManager.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Passes/PassPlugin.h"

#include <queue>
#include <unordered_map>

namespace llvm {

template <typename Fact> class DFA {
  using MeetFn = std::function<Fact(std::vector<Fact>)>;
  using TransferFn = std::function<Fact(Fact, BasicBlock *)>;

public:
  llvm::Function &F;
  std::unordered_map<llvm::BasicBlock *, Fact> InSets;
  std::unordered_map<llvm::BasicBlock *, Fact> OutSets;
  MeetFn Meet;
  TransferFn Transfer;
  Fact InitialEntryIn;
  Fact InitialEntryOut;
  Fact InitialIn;
  Fact InitialOut;

  DFA(llvm::Function &F, MeetFn M, TransferFn T, Fact IEI, Fact IEO, Fact II,
      Fact IO)
      : F(F), Meet(M), Transfer(T), InitialEntryIn(IEI), InitialEntryOut(IEO),
        InitialIn(II), InitialOut(IO) {}

  // After you initialize and run the DFA, you can get facts about the DFA very
  // easily.
  const Fact &getInSet(llvm::BasicBlock *BB) { return InSets.at(BB); }
  const std::unordered_map<llvm::BasicBlock *, Fact> getInSets() {
    return InSets;
  };
  const Fact &getOutSet(llvm::BasicBlock *BB) { return OutSets.at(BB); }
  const std::unordered_map<llvm::BasicBlock *, Fact> getOutSets() {
    return OutSets;
  };

  // You initialize the In Set and Out Set, and then after that you are done.
  // TODO: Generalize the DFA beyond Forward DFAs.
  void initializeAndRun() {
    // Initialize InSets and OutSets
    for (auto &BB : F) {
      if (&BB == &F.getEntryBlock()) {
        InSets[&BB] = InitialEntryIn;
        OutSets[&BB] = InitialEntryOut;
        continue;
      }
      InSets[&BB] = InitialIn;
      OutSets[&BB] = InitialOut;
    }

    std::queue<llvm::BasicBlock *> Worklist;
    for (auto &BB : F) {
      Worklist.push(&BB);
    }

    while (!Worklist.empty()) {
      BasicBlock *CurBB = Worklist.front();
      Worklist.pop();

      // Update In Set: Merge the out sets of all predecessors of CurBB
      std::vector<Fact> PredecessorFacts;
      if (CurBB != &F.getEntryBlock()) {
        for (auto PredBB : predecessors(CurBB)) {
          PredecessorFacts.push_back(OutSets.at(PredBB));
        }
        InSets[CurBB] = Meet(PredecessorFacts);
      }
      // Update Out Set
      Fact NewOut = Transfer(InSets[CurBB], CurBB);
      if (NewOut != OutSets[CurBB]) {
        OutSets[CurBB] = NewOut;
        for (auto SuccBB : successors(CurBB)) {
          Worklist.push(SuccBB);
        }
      }
    }
  }
};
} // namespace llvm
