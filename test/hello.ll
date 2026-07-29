define i32 @foo(i32) {
entry:
  %3 = shl nsw i32 %0, 1
  br label %exit
exit:
  ret i32 0
}
