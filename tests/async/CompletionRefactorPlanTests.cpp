#include <gtest/gtest.h>

#include <vector>

#include "ASFWDriver/Async/Track/TransactionCompletionHandler.hpp"
#include "ASFWDriver/Async/Core/TransactionManager.hpp"
#include "ASFWDriver/Async/Track/LabelAllocator.hpp"
#include "ASFWDriver/Async/Track/TxCompletion.hpp"
#include "ASFWDriver/Async/Engine/ATTrace.hpp"  // NowUs()
#include "Logging/Logging.hpp"  // For log stubs in tests

using namespace ASFW::Async;

namespace {

struct CallbackRecorder {
    int called{0};
    kern_return_t lastKr{kIOReturnError};
    std::vector<uint8_t> lastData{};
};

struct Harness {
    LabelAllocator allocator{};
    TransactionManager mgr{};
    TransactionCompletionHandler handler;
    bool initOk{false};

    Harness() : handler(&mgr, &allocator) {
        initOk = mgr.Initialize().has_value();
    }

    Transaction* AllocateTxn(uint8_t label,
                             uint32_t gen,
                             uint16_t nodeId,
                             uint8_t tcode,
                             CompletionStrategy strategy,
                             CallbackRecorder& cb) {
        auto res = mgr.Allocate(TLabel{label}, BusGeneration{gen}, NodeID{nodeId});
        EXPECT_TRUE(res.has_value());
        if (!res) {
            return nullptr;
        }
        Transaction* txn = *res;
        txn->SetCompletionStrategy(strategy);
        txn->SetTCode(tcode);
        txn->SetResponseHandler([&cb](kern_return_t kr, std::span<const uint8_t> data) {
            cb.called++;
            cb.lastKr = kr;
            cb.lastData.assign(data.begin(), data.end());
        });
        txn->TransitionTo(TransactionState::Submitted, "test");
        txn->TransitionTo(TransactionState::ATPosted, "test");
        return txn;
    }
};

TxCompletion MakeTx(uint8_t label, uint8_t ackCode, uint8_t eventCode = 0) {
    TxCompletion c{};
    c.tLabel = label;
    c.ackCode = ackCode;
    c.eventCode = static_cast<OHCIEventCode>(eventCode);
    return c;
}

}  // namespace

TEST(CompletionRefactorPlan, AckCompleteWriteCompletesOnAT) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/1, /*gen=*/1, /*node=*/0x1234,
                              /*tcode=*/0x1, CompletionStrategy::CompleteOnAT, cb);
    ASSERT_NE(txn, nullptr);

    h.handler.OnATCompletion(MakeTx(/*label=*/1, /*ackCode=*/0x0));

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    EXPECT_EQ(h.mgr.Find(TLabel{1}), nullptr);  // Extracted on completion
}

TEST(CompletionRefactorPlan, AckCompleteEventNormalizesLegacyAck8ForWrite) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/6, /*gen=*/1, /*node=*/0x1234,
                              /*tcode=*/0x1, CompletionStrategy::CompleteOnAT, cb);
    ASSERT_NE(txn, nullptr);

    h.handler.OnATCompletion(MakeTx(/*label=*/6,
                                    /*ackCode=*/0x8,
                                    /*eventCode=*/static_cast<uint8_t>(OHCIEventCode::kAckComplete)));

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    EXPECT_EQ(h.mgr.Find(TLabel{6}), nullptr);
}

TEST(CompletionRefactorPlan, AckPendingWriteWaitsForARThenCompletes) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/2, /*gen=*/2, /*node=*/0x2233,
                              /*tcode=*/0x1, CompletionStrategy::CompleteOnAT, cb);
    ASSERT_NE(txn, nullptr);

    h.handler.OnATCompletion(MakeTx(/*label=*/2, /*ackCode=*/0x1));

    // Should still be managed and waiting for AR
    Transaction* live = h.mgr.Find(TLabel{2});
    ASSERT_NE(live, nullptr);
    EXPECT_EQ(live->state(), TransactionState::AwaitingAR);
    EXPECT_EQ(cb.called, 0);

    auto key = live->GetMatchKey();
    h.handler.OnARResponse(key, /*rcode=*/0x0, {});

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    EXPECT_EQ(h.mgr.Find(TLabel{2}), nullptr);
}

TEST(CompletionRefactorPlan, ARArrivesBeforeAT_WinsRace) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/3, /*gen=*/3, /*node=*/0x3333,
                              /*tcode=*/0x1, CompletionStrategy::CompleteOnAT, cb);
    ASSERT_NE(txn, nullptr);

    auto key = txn->GetMatchKey();
    h.handler.OnARResponse(key, /*rcode=*/0x0, {});

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    EXPECT_EQ(h.mgr.Find(TLabel{3}), nullptr);

    // AT completion after AR should be ignored
    h.handler.OnATCompletion(MakeTx(/*label=*/3, /*ackCode=*/0x0));
    EXPECT_EQ(cb.called, 1);  // still only once
}

TEST(CompletionRefactorPlan, ReadRequiresAR_EvenIfAckComplete) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/4, /*gen=*/4, /*node=*/0x4444,
                              /*tcode=*/0x4, CompletionStrategy::CompleteOnAR, cb);
    ASSERT_NE(txn, nullptr);
    txn->SetSkipATCompletion(true);  // mimic RegisterTx behavior for reads

    h.handler.OnATCompletion(MakeTx(/*label=*/4, /*ackCode=*/0x0));

    Transaction* live = h.mgr.Find(TLabel{4});
    ASSERT_NE(live, nullptr);
    EXPECT_EQ(cb.called, 0);  // no completion yet

    h.handler.OnARResponse(live->GetMatchKey(), /*rcode=*/0x0, {});

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    EXPECT_EQ(h.mgr.Find(TLabel{4}), nullptr);
}

TEST(CompletionRefactorPlan, ARResponseMatchesWhenOnlyBusBitsDiffer) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/6, /*gen=*/6, /*node=*/0xffc2,
                              /*tcode=*/0x9, CompletionStrategy::CompleteOnAR, cb);
    ASSERT_NE(txn, nullptr);
    txn->SetSkipATCompletion(true);  // mimic RegisterTx behavior for lock/read operations
    txn->TransitionTo(TransactionState::ATCompleted, "test");
    txn->TransitionTo(TransactionState::AwaitingAR, "test");

    MatchKey wireKey{
        .node = NodeID{0x0002},
        .generation = BusGeneration{6},
        .label = TLabel{6},
    };
    const uint8_t previousOwner[8] = {0xff, 0xc0, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00};
    h.handler.OnARResponse(wireKey, /*rcode=*/0x0, std::span<const uint8_t>{previousOwner, sizeof(previousOwner)});

    EXPECT_EQ(cb.called, 1);
    EXPECT_EQ(cb.lastKr, kIOReturnSuccess);
    ASSERT_EQ(cb.lastData.size(), sizeof(previousOwner));
    EXPECT_EQ(h.mgr.Find(TLabel{6}), nullptr);
}

TEST(CompletionRefactorPlan, ARResponseRejectsDifferentNodeNumber) {
    // The manager may deliver cancellation during teardown; keep its sink alive.
    CallbackRecorder cb;
    Harness h;
    ASSERT_TRUE(h.initOk);
    auto* txn = h.AllocateTxn(/*label=*/7, /*gen=*/7, /*node=*/0xffc2,
                              /*tcode=*/0x9, CompletionStrategy::CompleteOnAR, cb);
    ASSERT_NE(txn, nullptr);
    txn->SetSkipATCompletion(true);
    txn->TransitionTo(TransactionState::ATCompleted, "test");
    txn->TransitionTo(TransactionState::AwaitingAR, "test");

    MatchKey wrongNodeKey{
        .node = NodeID{0x0003},
        .generation = BusGeneration{7},
        .label = TLabel{7},
    };
    h.handler.OnARResponse(wrongNodeKey, /*rcode=*/0x0, {});

    EXPECT_EQ(cb.called, 0);
    Transaction* live = h.mgr.Find(TLabel{7});
    ASSERT_NE(live, nullptr);
    EXPECT_EQ(live->state(), TransactionState::AwaitingAR);
}

TEST(CompletionRefactorPlan, FinalBusyEndsExactlyOneReadOrWrite) {
    for (const auto event : {OHCIEventCode::kAckBusyX, OHCIEventCode::kAckBusyA, OHCIEventCode::kAckBusyB}) {
        for (const auto strategy : {CompletionStrategy::CompleteOnAT, CompletionStrategy::CompleteOnAR}) {
            CallbackRecorder cb;
            Harness h;
            ASSERT_TRUE(h.initOk);
            auto* txn = h.AllocateTxn(5, 5, 0x5555, strategy == CompletionStrategy::CompleteOnAR ? 4 : 1, strategy, cb);
            ASSERT_NE(txn, nullptr);
            if (strategy == CompletionStrategy::CompleteOnAR) {
                txn->TransitionTo(TransactionState::ATCompleted, "posted read");
                txn->TransitionTo(TransactionState::AwaitingAR, "posted read");
            }
            auto completion = MakeTx(5, 0, static_cast<uint8_t>(event));
            h.handler.OnATCompletion(completion);
            h.handler.OnATCompletion(completion);
            EXPECT_EQ(h.mgr.Find(TLabel{5}), nullptr);
            EXPECT_EQ(cb.called, 1);
            EXPECT_EQ(cb.lastKr, kIOReturnBusy);
        }
    }
}
