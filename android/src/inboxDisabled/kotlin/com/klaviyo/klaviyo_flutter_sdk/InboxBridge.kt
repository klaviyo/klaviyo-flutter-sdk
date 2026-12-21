package com.klaviyo.klaviyo_flutter_sdk

/**
 * Default Mobile Inbox bridge: the native inbox module is not in this build.
 *
 * Compiled instead of `src/inboxEnabled` unless `klaviyoIncludeInbox=true` is
 * set in the host app's `gradle.properties`. Every call reports
 * [InboxErrorCodes.UNAVAILABLE], which the Dart layer surfaces as a typed
 * `KlaviyoInboxException` rather than a confusing null or a missing-method
 * error.
 *
 * The signatures mirror the enabled bridge exactly, so the plugin code that
 * calls them is identical in both builds.
 */
internal object InboxBridge {
    const val IS_AVAILABLE: Boolean = false

    /** Mirrors the native module's `InboxQuery.DEFAULT_PAGE_SIZE`. */
    const val DEFAULT_PAGE_SIZE: Int = 20

    private val unavailable =
        InboxBridgeResult.Failure(
            InboxErrorCodes.UNAVAILABLE,
            "Mobile Inbox requires the inbox module. " +
                "Add 'klaviyoIncludeInbox=true' to gradle.properties",
        )

    fun fetchPage(
        pageSize: Int,
        cursor: String?,
        readFilter: String?,
        archiveFilter: String?,
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Map<String, Any?>>) -> Unit,
    ) = onResult(unavailable)

    fun fetchUnreadCount(
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) = onResult(unavailable)

    fun updateMessageState(
        messageId: String,
        state: String,
        onResult: (InboxBridgeResult<Boolean>) -> Unit,
    ) = onResult(unavailable)

    /** @see updateMessageState, which reports the same unavailable result */
    fun trackMessageClick(
        messageId: String,
        actionId: String?,
        properties: Map<*, *>?,
        onResult: (InboxBridgeResult<Boolean>) -> Unit,
    ) = onResult(unavailable)

    /** @see updateMessageState, which reports the same unavailable result */
    fun updateMessageStates(
        state: String,
        filter: Map<*, *>?,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) = onResult(unavailable)

    /** @see updateMessageState, which reports the same unavailable result */
    fun updateMessageStatesByIds(
        state: String,
        messageIds: List<String>,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) = onResult(unavailable)

    /** @see KlaviyoInbox.clearAll */
    fun clearAll(
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) = onResult(unavailable)

    /**
     * No-op: without the inbox module there is no change signal to collect.
     */
    fun registerChangeObserver(onChanged: () -> Unit) = Unit

    /** No-op: nothing is ever registered in this build. */
    fun unregisterChangeObserver() = Unit
}
