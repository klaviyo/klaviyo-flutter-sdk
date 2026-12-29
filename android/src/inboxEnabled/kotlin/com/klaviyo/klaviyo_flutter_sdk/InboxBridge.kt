package com.klaviyo.klaviyo_flutter_sdk

import com.klaviyo.core.MissingKlaviyoModule
import com.klaviyo.core.Registry
import com.klaviyo.inbox.InboxArchiveFilter
import com.klaviyo.inbox.InboxChangeListener
import com.klaviyo.inbox.InboxContent
import com.klaviyo.inbox.InboxCursor
import com.klaviyo.inbox.InboxDestination
import com.klaviyo.inbox.InboxException
import com.klaviyo.inbox.InboxFilter
import com.klaviyo.inbox.InboxMessage
import com.klaviyo.inbox.InboxMessageType
import com.klaviyo.inbox.InboxPage
import com.klaviyo.inbox.InboxQuery
import com.klaviyo.inbox.InboxReadFilter
import com.klaviyo.inbox.InboxResult
import com.klaviyo.inbox.InboxStateChange
import com.klaviyo.inbox.KlaviyoInbox
import java.io.Serializable

/**
 * Opt-in Mobile Inbox bridge onto the native `com.klaviyo:inbox` module.
 *
 * Compiled instead of `src/inboxDisabled` only when `klaviyoIncludeInbox=true`
 * is set in the host app's `gradle.properties`. The module is opt-in, so that
 * property is off by default and the default build never sees this file.
 *
 * Uses the native module's callback API (`KlaviyoInbox`), which already runs
 * its store work off the main thread and delivers each result on the main
 * thread — so no database work happens on the main thread here, and no
 * coroutine plumbing is needed in the plugin.
 */
internal object InboxBridge {
    const val IS_AVAILABLE: Boolean = true

    /** Mirrors the native module's `InboxQuery.DEFAULT_PAGE_SIZE`. */
    const val DEFAULT_PAGE_SIZE: Int = 20

    /** @see KlaviyoInbox.fetchPage */
    fun fetchPage(
        pageSize: Int,
        cursor: String?,
        readFilter: String?,
        archiveFilter: String?,
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Map<String, Any?>>) -> Unit,
    ) {
        val query =
            try {
                InboxQuery(
                    // InboxQuery clamps pageSize to 1..100 itself; pass it
                    // through rather than duplicating the clamp here.
                    pageSize = pageSize,
                    cursor = cursor?.let(::InboxCursor),
                    readFilter = readFilter.toReadFilter(),
                    archiveFilter = archiveFilter.toArchiveFilter(),
                    types = types.toMessageTypes(),
                )
            } catch (e: IllegalArgumentException) {
                onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
                return
            }
        deliver(onResult, { page -> page.toBridgeMap() }) { done ->
            KlaviyoInbox.fetchPage(query, done)
        }
    }

    /**
     * @see KlaviyoInbox.fetchUnreadCount
     *
     * A null [types] counts every type.
     */
    fun fetchUnreadCount(
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) {
        val messageTypes =
            try {
                types.toMessageTypes()
            } catch (e: InvalidTypesException) {
                onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
                return
            }
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.fetchUnreadCount(messageTypes, done)
        }
    }

    /** @see KlaviyoInbox.updateMessageState */
    fun updateMessageState(
        messageId: String,
        state: String,
        onResult: (InboxBridgeResult<Boolean>) -> Unit,
    ) {
        val change =
            try {
                state.toStateChange()
            } catch (e: IllegalArgumentException) {
                onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
                return
            }
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.updateMessageState(messageId, change, done)
        }
    }

    /**
     * @see KlaviyoInbox.trackMessageClick
     *
     * Resolves whether the click was queued, which it is not when the message
     * or button is not found. A value in [properties] that is not Serializable
     * cannot be recorded on the event, so it is left out.
     */
    fun trackMessageClick(
        messageId: String,
        actionId: String?,
        properties: Map<*, *>?,
        onResult: (InboxBridgeResult<Boolean>) -> Unit,
    ) {
        val clickProperties: Map<String, Serializable?> =
            properties
                ?.mapNotNull { (key, value) ->
                    val name = key as? String
                    val serializable = value as? Serializable
                    if (name != null && serializable != null) {
                        name to serializable
                    } else {
                        Registry.log.warning(
                            "Dropping inbox click property '$key': " +
                                "${value?.javaClass?.simpleName ?: "null"} can't be recorded on the event",
                        )
                        null
                    }
                }?.toMap()
                ?: emptyMap()
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.trackMessageClick(messageId, actionId, clickProperties, done)
        }
    }

    /**
     * @see KlaviyoInbox.updateMessageState
     *
     * The bulk form: puts every message matching the filter into the state and
     * resolves how many changed. A message already in that state is not matched
     * or counted.
     */
    fun updateMessageStates(
        state: String,
        filter: Map<*, *>?,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) {
        val change: InboxStateChange
        val inboxFilter: InboxFilter
        try {
            change = state.toStateChange()
            inboxFilter = filter.toInboxFilter()
        } catch (e: IllegalArgumentException) {
            onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
            return
        }
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.updateMessageState(change, inboxFilter, done)
        }
    }

    /**
     * @see KlaviyoInbox.updateMessageState
     *
     * Sets [state] on the messages with [messageIds] and resolves how many
     * changed. Unknown IDs are ignored and a repeated ID counts once.
     */
    fun updateMessageStatesByIds(
        state: String,
        messageIds: List<String>,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) {
        val change =
            try {
                state.toStateChange()
            } catch (e: IllegalArgumentException) {
                onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
                return
            }
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.updateMessageState(change, messageIds, done)
        }
    }

    /**
     * @see KlaviyoInbox.clearAll
     *
     * A null [types] clears every type.
     */
    fun clearAll(
        types: List<*>? = null,
        onResult: (InboxBridgeResult<Int>) -> Unit,
    ) {
        val messageTypes =
            try {
                types.toMessageTypes()
            } catch (e: InvalidTypesException) {
                onResult(InboxBridgeResult.Failure(InboxErrorCodes.INVALID_ARGUMENTS, e.message))
                return
            }
        deliver(onResult, { it }) { done ->
            KlaviyoInbox.clearAll(messageTypes, done)
        }
    }

    /**
     * Collects the native inbox change signal while Dart is subscribed.
     *
     * `KlaviyoInbox.addChangeListener` collects `MobileInbox.changes` off the
     * main thread and invokes the listener on it, so no store work happens on
     * the main thread here. The listener is held until
     * [unregisterChangeObserver], which the plugin calls when the event channel
     * is cancelled, so it does not outlive the engine.
     *
     * Registering twice replaces the previous listener rather than leaking one.
     *
     * Never throws. The native inbox is a separate module that registers itself
     * at app startup, so it can be compiled in but not yet registered — in a
     * unit test, or if the provider never ran. `KlaviyoInbox.addChangeListener`
     * throws `MissingKlaviyoModule` in that case, which would escape the event
     * channel's `onListen` and break every other event on it. The inbox API
     * itself reports that state as INBOX_UNAVAILABLE instead, so this drops the
     * change signal and leaves the plugin's other streams working.
     */
    fun registerChangeObserver(onChanged: () -> Unit) {
        unregisterChangeObserver()
        val listener = InboxChangeListener { onChanged() }
        changeListener = listener
        try {
            KlaviyoInbox.addChangeListener(listener)
        } catch (e: MissingKlaviyoModule) {
            // No inbox provider in this process: nothing will ever change, and
            // the Dart layer learns that from its first fetch, not from here.
            changeListener = null
        }
    }

    /**
     * Stops collecting the native change signal. Safe to call when none is
     * registered.
     */
    fun unregisterChangeObserver() {
        changeListener?.let(KlaviyoInbox::removeChangeListener)
        changeListener = null
    }

    /**
     * The listener currently registered, if any. Held so it can be removed: the
     * native SDK keeps a reference until it is.
     */
    @Volatile
    private var changeListener: InboxChangeListener? = null

    /**
     * Bridges the native `InboxResult` shape onto [InboxBridgeResult], mapping
     * each documented native failure onto its Dart-facing code.
     *
     * `KlaviyoInbox` throws `MissingKlaviyoModule` synchronously when no inbox
     * provider is registered; that is delivered as
     * [InboxErrorCodes.UNAVAILABLE].
     */
    private fun <N, T> deliver(
        onResult: (InboxBridgeResult<T>) -> Unit,
        transform: (N) -> T,
        call: ((InboxResult<N>) -> Unit) -> Unit,
    ) {
        try {
            call(resultHandler(onResult, transform))
        } catch (e: MissingKlaviyoModule) {
            onResult(InboxBridgeResult.Failure(InboxErrorCodes.UNAVAILABLE, UNAVAILABLE_MESSAGE))
        }
    }

    private const val UNAVAILABLE_MESSAGE =
        "Mobile Inbox requires the inbox module, but no inbox provider is registered."

    private fun <N, T> resultHandler(
        onResult: (InboxBridgeResult<T>) -> Unit,
        transform: (N) -> T,
    ): (InboxResult<N>) -> Unit =
        { result ->
            when (result) {
                is InboxResult.Success -> {
                    onResult(InboxBridgeResult.Success(transform(result.value)))
                }

                is InboxResult.Failure -> {
                    onResult(
                        InboxBridgeResult.Failure(
                            codeFor(result.exception),
                            result.exception.message,
                        ),
                    )
                }
            }
        }

    /**
     * Maps a native inbox failure onto the Dart-facing error code. The native
     * module reports `InvalidCursor` for a bad cursor — including one issued
     * under different filters — and `StorageFailure` for everything else.
     */
    private fun codeFor(error: Throwable): String =
        when (error) {
            is InboxException.InvalidCursor -> InboxErrorCodes.INVALID_CURSOR
            else -> InboxErrorCodes.STORAGE_FAILURE
        }

    private fun InboxPage.toBridgeMap(): Map<String, Any?> =
        mapOf(
            "messages" to messages.map { it.toBridgeMap() },
            // The cursor is opaque: forward the native token verbatim.
            "nextCursor" to nextCursor?.token,
        )

    /**
     * The envelope plus typed `content`. `state` carries read and archived;
     * dates are epoch milliseconds.
     */
    private fun InboxMessage.toBridgeMap(): Map<String, Any?> =
        mapOf(
            "id" to id,
            "title" to title,
            "body" to body,
            "thumbnailUrl" to thumbnailUrl,
            "defaultDestination" to defaultDestination.toBridgeMap(),
            "sentAt" to sentAt,
            "delivery" to delivery.rawValue,
            "state" to
                mapOf(
                    "isRead" to state.isRead,
                    "isArchived" to state.isArchived,
                ),
            "attribution" to attribution,
            "content" to content.toBridgeMap(),
        )

    /**
     * A push becomes `type: "push"` with its payload; any other content keeps
     * its raw type string and JSON text as `type: "unknown"`.
     */
    private fun InboxContent.toBridgeMap(): Map<String, Any?> =
        when (this) {
            is InboxContent.Push -> {
                mapOf(
                    "type" to InboxMessageType.PUSH.toWireValue(),
                    "title" to content.title,
                    "body" to content.body,
                    "media" to
                        content.media?.let { media ->
                            mapOf("url" to media.url, "type" to media.type)
                        },
                    "actions" to
                        content.actions.map { action ->
                            mapOf(
                                "id" to action.id,
                                "label" to action.label,
                                "destination" to action.destination.toBridgeMap(),
                            )
                        },
                    "customData" to content.customData,
                    "badge" to content.badge.toBridgeBadge(),
                    "receivedAt" to content.receivedAt,
                )
            }

            is InboxContent.Unknown -> {
                mapOf(
                    "type" to InboxMessageType.UNKNOWN.toWireValue(),
                    "rawType" to rawType,
                    "json" to json,
                )
            }
        }

    /**
     * Android carries the push's notification count. It is sent in the
     * `notificationCount` slot of the shared four-field badge shape, with the
     * iOS-only fields null.
     */
    private fun Int?.toBridgeBadge(): Map<String, Any?>? =
        this?.let {
            mapOf(
                "apsBadge" to null,
                "config" to null,
                "value" to null,
                "notificationCount" to it,
            )
        }

    private fun InboxDestination.toBridgeMap(): Map<String, Any?> =
        mapOf(
            "type" to type.rawValue,
            "url" to url,
        )

    /**
     * The Dart wire value is the lowercased filter name. An absent value keeps
     * the native default rather than being an error.
     */
    private fun String?.toReadFilter(): InboxReadFilter =
        when (this?.lowercase()) {
            null, "all" -> InboxReadFilter.ALL
            "unread" -> InboxReadFilter.UNREAD
            "read" -> InboxReadFilter.READ
            else -> throw IllegalArgumentException("Unknown inbox read filter: $this")
        }

    /** @see toReadFilter */
    private fun String?.toArchiveFilter(): InboxArchiveFilter =
        when (this?.lowercase()) {
            null, "active" -> InboxArchiveFilter.ACTIVE
            "archived" -> InboxArchiveFilter.ARCHIVED
            "all" -> InboxArchiveFilter.ALL
            else -> throw IllegalArgumentException("Unknown inbox archive filter: $this")
        }

    /** The Dart wire value is the lowercased state name. */
    private fun String.toStateChange(): InboxStateChange =
        when (this) {
            "read" -> InboxStateChange.MARK_READ
            "unread" -> InboxStateChange.MARK_UNREAD
            "archived" -> InboxStateChange.ARCHIVE
            "unarchived" -> InboxStateChange.UNARCHIVE
            else -> throw IllegalArgumentException("Unknown inbox message state: $this")
        }

    /**
     * Maps the Dart filter map onto the native filter.
     *
     * Both fields are required: a bulk change with a missing filter would have
     * to guess which messages were meant, and the wrong guess changes or hides
     * data, so it is rejected instead.
     */
    private fun Map<*, *>?.toInboxFilter(): InboxFilter {
        if (this == null) {
            throw IllegalArgumentException("An inbox filter is required")
        }
        return InboxFilter.where(
            (this["readFilter"] as? String).toReadFilter(),
            (this["archiveFilter"] as? String).toArchiveFilter(),
            this["types"].toWireList().toMessageTypes(),
        )
    }

    private fun Any?.toWireList(): List<*>? =
        when (this) {
            null -> null
            is List<*> -> this
            else -> throw InvalidTypesException("Inbox types must be a list of type names")
        }

    /** Thrown for a `types` value that is not a list of known type names. */
    private class InvalidTypesException(
        message: String,
    ) : IllegalArgumentException(message)

    /**
     * Maps the wire `types` list onto the native set. Null stays null (every
     * type) and an empty list stays an empty set (no type). A name is the
     * lowercased [InboxMessageType] name, the same string the content map's
     * `type` key carries.
     */
    private fun List<*>?.toMessageTypes(): Set<InboxMessageType>? =
        this
            ?.map { name ->
                InboxMessageType.entries.firstOrNull { it.toWireValue() == name }
                    ?: throw InvalidTypesException("Unknown inbox message type: $name")
            }?.toSet()

    private fun InboxMessageType.toWireValue(): String = name.lowercase()
}
