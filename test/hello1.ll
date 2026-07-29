define i32 @foo(i32) {
entry:
  %2 = shl nsw i32 %0, 1
  %3 = shl nsw i32 %0, 1
  ret i32 %2
}
