# my-llvm-lib

```
export LLVM_DIR=<installation/dir/of/llvm/19>

mkdir build

cd build

cmake -DLT_LLVM_INSTALL_DIR=$LLVM_DIR .

make

opt -load-pass-plugin ./build/lib/libHelloWorld.so -passes=hello-world -disable-output test/hello.ll
```


DFAs:
- Liveness Analysis (Backward DFA)
- GVN (Forward DFA)
- General DFA infrastructure

Dominance utilities:
- Find dominators for a function.
- Construct the dominance tree.
- Compute the dominance frontier.

Loop optimization:
- SLP algorithm.
- Loop vectorization.
