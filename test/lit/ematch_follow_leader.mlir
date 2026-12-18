// RUN: tamagoyaki-opt %s --ematch-saturate="max-iters=1" | FileCheck %s

module @ir {
  func.func @nested(%arg0: i32, %arg1: i32) -> i32 {
    %0 = equivalence.graph -> (i32) {
      %a = arith.xori %arg0, %arg1 : i32
      %c_a = equivalence.class %a : i32
      %3 = equivalence.graph -> (i32) {
        // Equal to %a by commutativity, but with swapped operands it does not
        // match (x ^ y) | y against %d, so the only match is %a in the outer
        // graph, reached through the leader chain.
        %b = arith.xori %arg1, %arg0 : i32
        %c_b = equivalence.class %b leader %c_a : i32
        // CHECK:      %[[ORI:.*]] = arith.ori %arg0, %arg1
        %d = arith.ori %c_b, %arg1 : i32
        // CHECK-NEXT: %[[ROOT:.*]] = arith.ori
        // CHECK-NEXT: %[[EC:.*]] = equivalence.class %[[ROOT]], %[[ORI]] : i32
        equivalence.yield %d : i32
      }
      equivalence.yield %c_a : i32
    }
    return %0 : i32
  }
}

module @patterns {
  // (x ^ y) | y --> x | y

  pdl.pattern @ori_xori : benefit(1) {
    %type = pdl.type : i32
    %x = pdl.operand
    %y = pdl.operand

    %xor_op = pdl.operation "arith.xori" (%x, %y : !pdl.value, !pdl.value) -> (%type : !pdl.type)
    %xor = pdl.result 0 of %xor_op

    %root = pdl.operation "arith.ori" (%xor, %y : !pdl.value, !pdl.value) -> (%type : !pdl.type)

    pdl.rewrite %root {
      %newop = pdl.operation "arith.ori" (%x, %y : !pdl.value, !pdl.value) -> (%type : !pdl.type)
      %res = pdl.result 0 of %newop
      pdl.replace %root with (%res : !pdl.value)
    }
  }
}
