# Approval follow-up: request-side alert contract (#1279)

The notification-layer follow-up owns posting, dispatch, trigger provenance, owner routing and registration. This branch deliberately leaves `NotificationHub`, `AppModel+Notifications`, `PushRegistrar` and `PushSeal` unchanged.

## Required action entry point

```swift
func answerApprovalFromAlert(
    requestId: String,
    choice: ApprovalChoice,
    expectedDigest: String,
    expiresAt: Date?,
    owner: String,
    runtime: String,
    generation: Int?
) async throws -> ServerRequestCenter.AnswerOutcome
```

Call this on the owning center, never the focused center. `owner` is the gateway account ID (`center.client.account.id`). `runtime` is the original gateway runtime session ID. `generation` is the displayed `execution_generation`, or nil only for a legacy request that also has no generation. `requestId` is the immutable `params.request_id` / approval UUID, **not** `Entry.id`, a socket srq ID, a session ID, or `queue:<session>`. `Entry.id` remains the transport/projection alias; `Entry.immutableRequestId` exposes the separate immutable ID.

The method does no waiting or polling. Empty/incorrect ownership, runtime, request ID or digest, mismatched generation, an expired displayed deadline, an expired gateway deadline, a missing request or an ambiguous match returns `.gone` without sending anything. The digest is revalidated by the normal answer path immediately before sending. An unscoped legacy overload remains source-compatible but always returns `.gone`; previously posted alerts must be opened and reviewed again. The notification branch must adopt the new signature to restore actionable alerts.

Outcomes are `.accepted`, `.gone`, `.expired`, `.unconfirmed`, `.failed`. Transport failures still throw `PromptAnswerError`. A socket response write alone is `.unconfirmed`, not acceptance. Only an acknowledged positive queue result records a local choice and permits a success haptic. Zero/not-found closes neutrally. Unknown RPC result shapes are unconfirmed. Queue allows are never automatically retried; legacy non-authority queue allows are rejected. The displayed generation is pinned and checked again at the actual socket send boundary.

## Incident investigation (source evidence, not a reconstruction of the owner's phone)

* A local alert uses the exact center entry ID: `NotificationHub.observeRequest` passes `id` to `post`; it does not manufacture an approval ID from a session. Queue-only entries use `queue:<request_id>` in `ServerRequests.addQueueOnly`, not `queue:<session>`.
* `GatewayConnection` passes incoming srq IDs through unchanged; `OpenRequestsIntercept` also preserves `open_requests[].id`. Native code does not generate or guarantee global uniqueness of the server's srq ID.
* The repository's protocol evidence (`docs/spec/1x-questions.md`, “Where the fields come from”) says the immutable queue `request_id` is `uuid4().hex`; the local fixture independently uses `uuid.uuid4().hex` for each `QueueEntry`. That is not a reusable session queue ID. Actual historical gateway/server logs were not available, so reuse of a legacy srq ID in that incident is not proven or excluded.
* The old local action path looked up only an entry ID on the focused center and waited up to six seconds. It could answer a later request **if that later entry had the same ID** (including a cross-gateway collision). A different request ID in the same session did not match. Timing inside the six-second window alone is not proof of this cause.
* `NotificationHub.respond` only calls `answerLocal` for explicit `approve`/`deny` actions. A default banner tap goes through navigation, not this answer path. The code explicitly supports background/Apple Watch notification action callbacks. No separate Siri approval intent calling this method was found.
* The DEBUG auto-answer helper is restricted to `FakeChatSession` on the supplied baseline; it cannot answer a production chat through that helper.

* The old same-srq upsert refreshed `params` but retained the entry's original `queueRequestId`. If a gateway reused an srq alias for another immutable request in the same runtime, this could leave the old decision attached to the new transport. The follow-up revokes that old entry on immutable-ID, runtime or generation drift, and requires a fresh authoritative delivery/review. A regression explicitly reuses one srq alias for A and B with different immutable IDs and sends no answer from A's action.
* The new immutable-ID action API removes the six-second lookup window rather than attempting to make it safer. Regression coverage includes an expired A with B still open in the same runtime, cross-gateway collisions, a lost socket write, zero/not-found results, later deadline merge and a real scheduled expiry, bounded eventless status, legacy queue refusal and queue-to-live completion.
