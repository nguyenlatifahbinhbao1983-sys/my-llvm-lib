; Diamond: CSE must REFUSE to rewrite (negative test).
;
;            entry
;           /      \
;        left      right
;      %l=a+b     %r=a+b
;           \      /
;            merge
;           %m = a+b
;
; %a + %b is computed on BOTH arms, so it is "available" at merge (in every
; predecessor's OUT, hence in IN[merge]). BUT neither %l nor %r dominates
; merge -- each is defined on only one path. So there is NO single dominating
; value to reuse; replacing %m would be unsound (it would need a phi, i.e. PRE).
;
; Correct behavior: the pass finds %a+%b available at %m, searches the def-set
; { %l, %r }, finds NONE dominates %m, and SKIPS. %m must remain unchanged.
;
; This exercises the cross-block IN[BB] path AND the dominance-failure branch,
; which hello2.ll (same-block, always-dominates) does not.
define i32 @diamond(i32 %a, i32 %b, i1 %c) {
entry:
  br i1 %c, label %left, label %right

left:
  %l = add i32 %a, %b
  br label %merge

right:
  %r = add i32 %a, %b
  br label %merge

merge:
  %m = add i32 %a, %b
  ret i32 %m
}
