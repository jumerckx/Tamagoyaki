// RUN: tamagoyaki-opt --print-int-range %s -o /dev/null | FileCheck %s --check-prefixes=CHECK,STOCK
// RUN: tamagoyaki-opt --print-int-range=widening=one-sided %s -o /dev/null | FileCheck %s --check-prefixes=CHECK,ONESIDED

// CHECK-LABEL: block arg #0 of func.func region #0): unsigned : [0, 255] signed : [-128, 127]
func.func @straight_line(%arg0: i8) -> i32 {
  // CHECK: %0 (arith.extui): unsigned : [0, 255] signed : [0, 255]
  %0 = arith.extui %arg0 : i8 to i32
  // CHECK: %c5_i32 (arith.constant): unsigned : [5, 5] signed : [5, 5]
  %c5 = arith.constant 5 : i32
  // CHECK: %1 (arith.addi): unsigned : [5, 260] signed : [5, 260]
  %1 = arith.addi %0, %c5 : i32
  return %1 : i32
}

// x = 1; while (true) { x = x + 5 }, with a non-wrapping add. Stock widening
// loses the lower bound of x; one-sided widening keeps it: x in [1, INT_MAX].
func.func @growing_counter() -> i32 {
  %x0 = arith.constant 1 : i32
  %x = scf.while (%xi = %x0) : (i32) -> (i32) {
    %true = arith.constant true
    scf.condition(%true) %xi : i32
  } do {
  ^bb0(%xi: i32):
    %c5 = arith.constant 5 : i32
    %add = arith.addi %xi, %c5 overflow<nsw, nuw> : i32
    scf.yield %add : i32
  }
  return %x : i32
}
// STOCK:    (block arg #0 of scf.while region #1): unsigned : [0, 4294967295] signed : [-2147483648, 2147483647]
// STOCK:    (arith.addi): unsigned : [5, 4294967295] signed : [-2147483643, 2147483647]
// ONESIDED: (block arg #0 of scf.while region #1): unsigned : [1, 4294967295] signed : [1, 2147483647]
// ONESIDED: (arith.addi): unsigned : [6, 2147483647] signed : [6, 2147483647]

// An e-class's range is the intersection of its operands' ranges.
// CHECK-LABEL: block arg #1 of func.func region #0
// The graph's result takes the yielded value's range, even though that value
// depends on the cyclic class %kc.
// CHECK: (equivalence.graph): unsigned : [100, 510] signed : [100, 510]
func.func @eclass(%i: i8, %j: i8) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %a = arith.extui %i : i8 to i32
    %jj = arith.extui %j : i8 to i32
    %c100 = arith.constant 100 : i32
    // CHECK: (arith.addi): unsigned : [100, 355] signed : [100, 355]
    %b = arith.addi %jj, %c100 overflow<nuw> : i32
    // CHECK: (equivalence.class): unsigned : [100, 255] signed : [100, 255]
    %k = equivalence.class %a, %b : i32
    // An operand that depends on the class itself does not block inference.
    %c255 = arith.constant 255 : i32
    %y = arith.andi %kc, %c255 : i32
    // CHECK: (equivalence.class): unsigned : [0, 255] signed : [0, 255]
    %kc = equivalence.class %a, %y : i32
    // Disjoint operand ranges leave the class without a range.
    %c1 = arith.constant 1 : i32
    // CHECK: %c2_i32 (arith.constant)
    %c2 = arith.constant 2 : i32
    // CHECK-NOT: equivalence.class
    %kd = equivalence.class %c1, %c2 : i32
    // CHECK: (arith.addi): unsigned : [100, 510] signed : [100, 510]
    %r = arith.addi %k, %kc : i32
    equivalence.yield %r : i32
  }
  return %0 : i32
}
