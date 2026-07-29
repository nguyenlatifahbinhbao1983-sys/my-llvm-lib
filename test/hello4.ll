; Positive rewrite ACROSS a diamond: the redundant def sits in the block that
; DOMINATES the merge (entry), not on the arms -- so unlike hello3.ll, a single
; dominating value exists and the rewrite is legal.
;
;            entry
;          %e = a+b          (entry dominates merge)
;          /      \
;        left     right      (arms compute nothing)
;          \      /
;           merge
;         %m = a+b           (redundant; %e dominates merge -> RAUW %m -> %e)
;         %r = mul %m, 3
;
; Contrast hello3.ll: there the defs lived on the arms, so NO def dominated the
; merge and the pass skipped. Here the def is above the split, so merge's
; recomputation is fully redundant on every path AND has a dominating value to
; reuse -- the pass must rewrite.
;
; Expected: %r = mul i32 %e, 3 (%m's use repointed to %e; %m left dead).
define i32 @diamond(i32 %a, i32 %b, i1 %c) {
entry:
  %e = add i32 %a, %b
  br i1 %c, label %left, label %right

left:
  br label %merge

right:
  br label %merge

merge:
  %m = add i32 %a, %b
  %r = mul i32 %m, 3
  ret i32 %r
}
