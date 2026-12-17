// RUN: tamagoyaki-opt --equivalence-inline %s | FileCheck %s


func.func @f(%x: i32) -> i32 {
  %c1 = arith.constant 1 : i32
  %y = arith.addi %x, %c1 : i32
  return %y : i32
}

// CHECK-LABEL: func.func @main
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:         equivalence.graph
// CHECK:           %[[X:.*]] = equivalence.class %[[A]] : i32
// CHECK-DAG:       %[[CALL:.*]] = func.call @f(%[[X]]) : (i32) -> i32
// CHECK-DAG:       %[[ADD:.*]] = arith.addi %[[X]], %{{.*}} : i32
// CHECK:           %[[RES:.*]] = equivalence.class %[[CALL]], %[[ADD]] : i32
// CHECK:           equivalence.yield %[[RES]] : i32
func.func @main(%a: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %x = equivalence.class %a : i32
    %res = func.call @f(%x) : (i32) -> i32
    equivalence.yield %res : i32
  }
  return %0 : i32
}


// CHECK-LABEL: func.func @main2
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:         equivalence.graph
// CHECK:           %[[X:.*]] = equivalence.class %[[A]] : i32
// CHECK-DAG:       %[[CALL:.*]] = func.call @f(%[[X]]) : (i32) -> i32
// CHECK-DAG:       %[[ADD:.*]] = arith.addi %[[X]], %{{.*}} : i32
// CHECK:           %[[RES:.*]] = equivalence.class %[[CALL]], %[[ADD]] : i32
// CHECK:           equivalence.yield %[[RES]] : i32
func.func @main2(%a: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %x = equivalence.class %a : i32
    %res = func.call @f(%x) : (i32) -> i32
    %c = equivalence.class %res : i32 // class already present
    equivalence.yield %c : i32
  }
  return %0 : i32
}

// CHECK-LABEL: func.func @identity
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:           %[[X:.*]] = equivalence.class %[[A]], %[[CALL:.*]] : i32
// CHECK-NEXT:      %[[CALL]] = func.call @id(%[[X]]) : (i32) -> i32
// CHECK-NEXT:      equivalence.yield %[[X]] : i32

func.func @id(%x: i32) -> i32 {
  return %x : i32
}

func.func @identity(%a: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %x = equivalence.class %a : i32
    %res = func.call @id(%x) : (i32) -> i32
    equivalence.yield %res : i32
  }
  return %0 : i32
}

// CHECK-LABEL: func.func @multi_block
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:           %[[X:.*]] = equivalence.class %[[A]] : i32
// CHECK-NEXT:      %[[CALL:.*]] = func.call @two_blocks(%[[X]]) : (i32) -> i32
// CHECK-NEXT:      equivalence.yield %[[CALL]] : i32

func.func @two_blocks(%x: i32) -> i32 {
  cf.br ^bb1
^bb1:
  return %x : i32
}

func.func @multi_block(%a: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %x = equivalence.class %a : i32
    %res = func.call @two_blocks(%x) : (i32) -> i32
    equivalence.yield %res : i32
  }
  return %0 : i32
}

// CHECK-LABEL: func.func @nested_graph
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:           %[[X:.*]] = equivalence.class %[[A]] : i32
// CHECK-NOT:       equivalence.graph
// CHECK-NEXT:      %[[C1:.*]] = arith.constant 1 : i32
// CHECK-NEXT:      %[[CALL:.*]] = func.call @g(%[[X]]) : (i32) -> i32
// CHECK-NEXT:      %[[C1_G:.*]] = arith.constant 1 : i32
// CHECK-NEXT:      %[[ADD:.*]] = arith.addi %[[X]], %[[C1_G]] : i32
// CHECK-NEXT:      %[[RES:.*]] = equivalence.class %[[CALL]], %[[ADD]] : i32
// CHECK-NEXT:      equivalence.yield %[[RES]], %[[C1]] : i32, i32

func.func @g(%x: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %c1 = arith.constant 1 : i32
    %y = arith.addi %x, %c1 : i32
    equivalence.yield %y : i32
  }
  return %0 : i32
}

func.func @nested_graph(%a: i32) -> (i32, i32) {
  %0, %1 = equivalence.graph -> (i32, i32) {
    %x = equivalence.class %a : i32
    %c1 = arith.constant 1 : i32 // inline pass does not deduplicate
    %res = func.call @g(%x) : (i32) -> i32
    equivalence.yield %res, %c1 : i32, i32
  }
  return %0, %1 : i32, i32
}

// CHECK-LABEL: func.func @nested_graph_not_alone
// CHECK-SAME:    (%[[A:.*]]: i32)
// CHECK:           %[[X:.*]] = equivalence.class %[[A]] : i32
// CHECK:           %[[CALL:.*]] = func.call @h(%[[X]]) : (i32) -> i32
// CHECK:           %[[G:.*]] = equivalence.graph -> (i32) {
// CHECK:           %[[MUL:.*]] = arith.muli %[[G]], %[[G]] : i32
// CHECK:           %[[RES:.*]] = equivalence.class %[[CALL]], %[[MUL]] : i32

func.func @h(%x: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %c1 = arith.constant 1 : i32
    %y = arith.addi %x, %c1 : i32
    equivalence.yield %y : i32
  }
  %1 = arith.muli %0, %0 : i32
  return %1 : i32
}

func.func @nested_graph_not_alone(%a: i32) -> i32 {
  %0 = equivalence.graph -> (i32) {
    %x = equivalence.class %a : i32
    %res = func.call @h(%x) : (i32) -> i32
    equivalence.yield %res : i32
  }
  return %0 : i32
}
