//===- PrintIntRange.cpp - Integer range analysis test pass -----*- C++ -*-===//
//
// This file is licensed under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
// Driver for the `print-int-range` test pass, which runs integer range analysis
// over a module (equivalence graphs included) and prints the inferred range of
// every integer value.
//
//===----------------------------------------------------------------------===//

#include "EquivalenceDialect.h"

#include "mlir/Analysis/DataFlow/ConstantPropagationAnalysis.h"
#include "mlir/Analysis/DataFlow/DeadCodeAnalysis.h"
#include "mlir/Analysis/DataFlow/IntegerRangeAnalysis.h"
#include "mlir/Analysis/DataFlowFramework.h"
#include "mlir/IR/AsmState.h"
#include "mlir/IR/BuiltinOps.h"
#include "llvm/Support/raw_ostream.h"

using namespace mlir;
using namespace mlir::equivalence;

namespace mlir::equivalence {
#define GEN_PASS_DEF_PRINTINTRANGE
#include "EquivalencePasses.h.inc"

namespace {

/// Integer range lattice with classic one-sided interval widening at merge
/// points: a bound that grew jumps to the type's limit, a stable bound stays.
class OneSidedRangeLattice : public dataflow::Lattice<IntegerValueRange> {
public:
  MLIR_DEFINE_EXPLICIT_INTERNAL_INLINE_TYPE_ID(OneSidedRangeLattice)
  using Lattice::Lattice;
  // Transfer functions join through this overload; it must not widen.
  using Lattice::join;

  ChangeResult join(const dataflow::AbstractSparseLattice &rhs) override {
    IntegerValueRange old = getValue();
    ChangeResult changed = Lattice::join(rhs);
    if (changed == ChangeResult::NoChange || old.isUninitialized())
      return changed;
    const ConstantIntRanges &o = old.getValue(), &n = getValue().getValue();
    unsigned width = n.umin().getBitWidth();
    getValue() = IntegerValueRange(ConstantIntRanges(
        n.umin().ult(o.umin()) ? APInt::getMinValue(width) : n.umin(),
        n.umax().ugt(o.umax()) ? APInt::getMaxValue(width) : n.umax(),
        n.smin().slt(o.smin()) ? APInt::getSignedMinValue(width) : n.smin(),
        n.smax().sgt(o.smax()) ? APInt::getSignedMaxValue(width) : n.smax()));
    return ChangeResult::Change;
  }
};

/// Same transfer functions as IntegerRangeAnalysis (InferIntRangeInterface),
/// on the one-sided widening lattice.
class OneSidedRangeAnalysis
    : public dataflow::SparseForwardDataFlowAnalysis<OneSidedRangeLattice> {
public:
  MLIR_DEFINE_EXPLICIT_INTERNAL_INLINE_TYPE_ID(OneSidedRangeAnalysis)
  using SparseForwardDataFlowAnalysis::SparseForwardDataFlowAnalysis;

  void setToEntryState(OneSidedRangeLattice *lattice) override {
    propagateIfChanged(lattice, lattice->join(IntegerValueRange::getMaxRange(
                                    lattice->getAnchor())));
  }

  LogicalResult
  visitOperation(Operation *op, ArrayRef<const OneSidedRangeLattice *> operands,
                 ArrayRef<OneSidedRangeLattice *> results) override {
    auto inferrable = dyn_cast<InferIntRangeInterface>(op);
    if (!inferrable) {
      setAllToEntryStates(results);
      return success();
    }
    auto argRanges = llvm::map_to_vector(
        operands, [](const OneSidedRangeLattice *l) { return l->getValue(); });
    inferrable.inferResultRangesFromOptional(
        argRanges, [&](Value v, const IntegerValueRange &range) {
          auto result = dyn_cast<OpResult>(v);
          if (!result)
            return;
          OneSidedRangeLattice *lattice = results[result.getResultNumber()];
          propagateIfChanged(lattice, lattice->join(range));
        });
    return success();
  }
};

/// Sparse constant propagation that evaluates an e-class from the operands it
/// knows so far. The stock analysis waits until every operand is known, so a
/// class on a cycle (an operand that uses the class result) is never
/// evaluated, and DeadCodeAnalysis then never marks the graph's exit live.
class EClassConstantPropagation : public dataflow::SparseConstantPropagation {
public:
  MLIR_DEFINE_EXPLICIT_INTERNAL_INLINE_TYPE_ID(EClassConstantPropagation)
  using SparseConstantPropagation::SparseConstantPropagation;

  LogicalResult visitOperation(
      Operation *op,
      ArrayRef<const dataflow::Lattice<dataflow::ConstantValue> *> operands,
      ArrayRef<dataflow::Lattice<dataflow::ConstantValue> *> results) override {
    if (!isa<ClassOp>(op))
      return SparseConstantPropagation::visitOperation(op, operands, results);
    // All operands denote the same value: a known constant operand makes the
    // class that constant; otherwise any known operand makes it unknown.
    std::optional<dataflow::ConstantValue> value;
    for (const auto *operand : operands) {
      const dataflow::ConstantValue &cv = operand->getValue();
      if (cv.isUninitialized())
        continue;
      if (!value || !value->getConstantValue()) {
        value = cv;
      } else if (cv.getConstantValue() &&
                 cv.getConstantValue() != value->getConstantValue()) {
        setAllToEntryStates(results);
        return success();
      }
    }
    if (value)
      propagateIfChanged(results[0], results[0]->join(*value));
    return success();
  }
};

class PrintIntRange : public impl::PrintIntRangeBase<PrintIntRange> {
public:
  using impl::PrintIntRangeBase<PrintIntRange>::PrintIntRangeBase;
  void runOnOperation() final {
    if (widening == "stock") {
      run<dataflow::IntegerRangeAnalysis, dataflow::IntegerValueRangeLattice>();
    } else if (widening == "one-sided") {
      run<OneSidedRangeAnalysis, OneSidedRangeLattice>();
    } else {
      emitError(getOperation().getLoc())
          << "unknown widening '" << widening
          << "', expected 'stock' or 'one-sided'";
      signalPassFailure();
    }
  }

private:
  template <typename AnalysisT, typename LatticeT> void run() {
    ModuleOp module = getOperation();
    DataFlowSolver solver;
    solver.load<dataflow::DeadCodeAnalysis>();
    solver.load<EClassConstantPropagation>();
    solver.load<AnalysisT>();
    if (failed(solver.initializeAndRun(module)))
      return signalPassFailure();

    AsmState asmState(module);
    auto print = [&](Value value, auto describe) {
      auto *lattice = solver.template lookupState<LatticeT>(value);
      if (!lattice || lattice->getValue().isUninitialized())
        return;
      value.printAsOperand(llvm::outs(), asmState);
      llvm::outs() << " (";
      describe();
      llvm::outs() << "): " << lattice->getValue().getValue() << "\n";
    };
    module.walk<WalkOrder::PreOrder>([&](Operation *op) {
      for (Value result : op->getResults())
        print(result, [&] { llvm::outs() << op->getName(); });
      for (Region &region : op->getRegions())
        for (Block &block : region)
          for (BlockArgument arg : block.getArguments())
            print(arg, [&] {
              llvm::outs() << "block arg #" << arg.getArgNumber() << " of "
                           << op->getName() << " region #"
                           << region.getRegionNumber();
            });
    });
  }
};

} // namespace
} // namespace mlir::equivalence
