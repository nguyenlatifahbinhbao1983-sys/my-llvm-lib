; Most trivial CSE case: single block, redundant expression that is USED.
;
; %add2 recomputes %a + %b, already computed by %add1 earlier in the same
; block, so %add1 dominates %add2. Because %prod consumes %add2, a correct
; CSE must repoint that use (RAUW %add2 -> %add1) and then erase %add2.
;
; Expected after the pass:
;   %add1 = add i32 %a, %b
;   %prod = mul i32 %add1, %add1
;   ret i32 %prod
; (%add2 gone; %prod's second operand now %add1)
define i32 @foo(i32 %a, i32 %b) {
entry:
  %add1 = add i32 %a, %b
  %add2 = add i32 %a, %b
  %prod = mul i32 %add1, %add2
  ret i32 %prod
}
