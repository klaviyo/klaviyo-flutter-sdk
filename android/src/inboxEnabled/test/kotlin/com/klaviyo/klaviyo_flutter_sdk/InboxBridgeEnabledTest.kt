package com.klaviyo.klaviyo_flutter_sdk

import com.klaviyo.core.MissingKlaviyoModule
import com.klaviyo.core.Registry
import com.klaviyo.core.config.Log
import com.klaviyo.inbox.InboxAction
import com.klaviyo.inbox.InboxArchiveFilter
import com.klaviyo.inbox.InboxChangeListener
import com.klaviyo.inbox.InboxClearCallback
import com.klaviyo.inbox.InboxContent
import com.klaviyo.inbox.InboxCountCallback
import com.klaviyo.inbox.InboxCursor
import com.klaviyo.inbox.InboxDestination
import com.klaviyo.inbox.InboxDestinationType
import com.klaviyo.inbox.InboxException
import com.klaviyo.inbox.InboxFilter
import com.klaviyo.inbox.InboxMedia
import com.klaviyo.inbox.InboxMessage
import com.klaviyo.inbox.InboxMessageDelivery
import com.klaviyo.inbox.InboxMessageState
import com.klaviyo.inbox.InboxMessageType
import com.klaviyo.inbox.InboxPage
import com.klaviyo.inbox.InboxPageCallback
import com.klaviyo.inbox.InboxQuery
import com.klaviyo.inbox.InboxReadFilter
import com.klaviyo.inbox.InboxResult
import com.klaviyo.inbox.InboxStateChange
import com.klaviyo.inbox.InboxUpdateCallback
import com.klaviyo.inbox.KlaviyoInbox
import com.klaviyo.inbox.PushContent
import io.mockk.every
import io.mockk.just
import io.mockk.mockk
import io.mockk.mockkObject
import io.mockk.mockkStatic
import io.mockk.runs
import io.mockk.unmockkObject
import io.mockk.unmockkStatic
import io.mockk.verify
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.Serializable

/**
 * Tests for the inbox-enabled bridge (change observer, click tracking, message
 * mapping and `types` handling), compiled only when
 * `klaviyoIncludeInbox=true` so this file exercises the real implementation
 * rather than the disabled stub.
 *
 * The bridge calls `KlaviyoInbox`'s `@JvmStatic` helpers, so they are mocked
 * statically here. That lets the test assert the register/replace/unregister
 * contract without a device or a registered native module.
 */
class InboxBridgeEnabledTest {
    private lateinit var log: Log

    @Before
    fun setUp() {
        log = mockk(relaxed = true)
        mockkObject(Registry)
        every { Registry.log } returns log
        mockkStatic(KlaviyoInbox::class)
    }

    @After
    fun tearDown() {
        unmockkStatic(KlaviyoInbox::class)
        unmockkObject(Registry)
        InboxBridge.unregisterChangeObserver()
    }

    @Test
    fun `registering forwards through to the native module`() {
        val added = mutableListOf<InboxChangeListener>()
        every { KlaviyoInbox.addChangeListener(capture(added)) } just runs

        InboxBridge.registerChangeObserver { }

        verify(exactly = 1) { KlaviyoInbox.addChangeListener(any()) }
        assert(added.size == 1)
    }

    @Test
    fun `registering does not throw when the inbox provider is not registered`() {
        // The inbox module registers its provider at app startup, so it can be
        // compiled in but absent at runtime. `addChangeListener` throws then,
        // and an escaping throw would break the whole event channel: the call
        // happens inside the plugin's onListen.
        every { KlaviyoInbox.addChangeListener(any()) } throws
            com.klaviyo.core.MissingKlaviyoModule("inbox")

        InboxBridge.registerChangeObserver { }

        // Nothing to remove either, since registration failed.
        InboxBridge.unregisterChangeObserver()
        verify(exactly = 0) { KlaviyoInbox.removeChangeListener(any()) }
    }

    @Test
    fun `registering twice replaces rather than leaking a listener`() {
        val added = mutableListOf<InboxChangeListener>()
        val removed = mutableListOf<InboxChangeListener>()
        every { KlaviyoInbox.addChangeListener(capture(added)) } just runs
        every { KlaviyoInbox.removeChangeListener(capture(removed)) } just runs

        InboxBridge.registerChangeObserver { }
        InboxBridge.registerChangeObserver { }

        verify(exactly = 2) { KlaviyoInbox.addChangeListener(any()) }
        // The first listener is removed before the second is added, so the
        // native module never holds two.
        verify(exactly = 1) { KlaviyoInbox.removeChangeListener(any()) }
        assert(removed.size == 1)
        assert(added.size == 2)
    }

    @Test
    fun `unregistering removes the listener it registered`() {
        val added = mutableListOf<InboxChangeListener>()
        every { KlaviyoInbox.addChangeListener(capture(added)) } just runs
        every { KlaviyoInbox.removeChangeListener(any()) } just runs

        InboxBridge.registerChangeObserver { }
        InboxBridge.unregisterChangeObserver()

        verify(exactly = 1) { KlaviyoInbox.removeChangeListener(added.single()) }
    }

    @Test
    fun `unregistering twice removes once and does not throw`() {
        every { KlaviyoInbox.addChangeListener(any()) } just runs
        every { KlaviyoInbox.removeChangeListener(any()) } just runs

        InboxBridge.registerChangeObserver { }
        InboxBridge.unregisterChangeObserver()
        InboxBridge.unregisterChangeObserver()

        verify(exactly = 1) { KlaviyoInbox.removeChangeListener(any()) }
    }

    @Test
    fun `unregistering with nothing registered does not call the native module`() {
        every { KlaviyoInbox.removeChangeListener(any()) } just runs

        InboxBridge.unregisterChangeObserver()

        verify(exactly = 0) { KlaviyoInbox.removeChangeListener(any()) }
    }

    @Test
    fun `the registered listener invokes the plugin callback`() {
        val added = mutableListOf<InboxChangeListener>()
        every { KlaviyoInbox.addChangeListener(capture(added)) } just runs

        var changes = 0
        InboxBridge.registerChangeObserver { changes++ }
        added.single().onChange()

        assert(changes == 1)
    }

    /**
     * Drives `trackMessageClick` and returns the IDs, properties and callback it
     * handed to native, so each test can answer as native would.
     */
    private class ClickCall {
        var messageId: String? = null
        var actionId: String? = null
        var properties: Map<String, Serializable?>? = null
        var callback: InboxUpdateCallback? = null
    }

    private fun captureClick(): ClickCall {
        val call = ClickCall()
        every {
            KlaviyoInbox.trackMessageClick(any<String>(), any(), any(), any<InboxUpdateCallback>())
        } answers {
            call.messageId = firstArg()
            call.actionId = secondArg()
            call.properties = thirdArg()
            call.callback = arg(3)
        }
        return call
    }

    @Test
    fun `a click is forwarded to native by message id`() {
        val call = captureClick()

        InboxBridge.trackMessageClick("msg-1", "shop", mapOf("screen" to "inbox")) { }

        assertEquals("msg-1", call.messageId)
        assertEquals("shop", call.actionId)
        assertEquals(mapOf<String, Serializable?>("screen" to "inbox"), call.properties)
    }

    @Test
    fun `a click with no action or properties sends none`() {
        val call = captureClick()

        InboxBridge.trackMessageClick("msg-1", null, null) { }

        assertEquals(null, call.actionId)
        assertEquals(emptyMap<String, Serializable?>(), call.properties)
    }

    @Test
    fun `a click native queued resolves true`() {
        val call = captureClick()
        var result: InboxBridgeResult<Boolean>? = null

        InboxBridge.trackMessageClick("msg-1", null, null) { result = it }
        call.callback!!.onResult(InboxResult.Success(true))

        assertEquals(true, (result as InboxBridgeResult.Success).value)
    }

    @Test
    fun `a click for a missing message or button resolves false and does not throw`() {
        val call = captureClick()
        var result: InboxBridgeResult<Boolean>? = null

        InboxBridge.trackMessageClick("gone", "nope", null) { result = it }
        call.callback!!.onResult(InboxResult.Success(false))

        assertEquals(false, (result as InboxBridgeResult.Success).value)
    }

    @Test
    fun `a native storage failure on a click resolves as a failure`() {
        val call = captureClick()
        var result: InboxBridgeResult<Boolean>? = null

        InboxBridge.trackMessageClick("msg-1", null, null) { result = it }
        call.callback!!.onResult(
            InboxResult.Failure(InboxException.StorageFailure("disk full", null)),
        )

        assertTrue(result is InboxBridgeResult.Failure)
    }

    @Test
    fun `a click property native cannot record is dropped and logged`() {
        val call = captureClick()

        InboxBridge.trackMessageClick(
            "msg-1",
            null,
            mapOf("screen" to "inbox", "bad" to Any(), "none" to null),
        ) { }

        assertEquals(mapOf<String, Serializable?>("screen" to "inbox"), call.properties)
        verify(exactly = 2) { log.warning(any()) }
    }

    private fun fetchOnePage(message: InboxMessage): Map<String, Any?> {
        every { KlaviyoInbox.fetchPage(any(), any<InboxPageCallback>()) } answers {
            arg<InboxPageCallback>(1)
                .onResult(InboxResult.Success(InboxPage(listOf(message), InboxCursor("next"))))
        }
        var page: Map<String, Any?>? = null
        InboxBridge.fetchPage(20, null, null, null) {
            page = (it as InboxBridgeResult.Success).value
        }
        return page!!
    }

    private fun message(content: InboxContent) =
        InboxMessage(
            id = "msg-1",
            content = content,
            title = "Row title",
            body = "Row body",
            thumbnailUrl = "https://example.com/t.png",
            defaultDestination = InboxDestination(InboxDestinationType.DEEP_LINK, "app://home"),
            sentAt = 1_700_000_000_000L,
            delivery = InboxMessageDelivery.CAPTURED,
            state = InboxMessageState(isRead = true, isArchived = false),
            attribution = mapOf("message_id" to "abc"),
        )

    @Suppress("UNCHECKED_CAST")
    @Test
    fun `a push maps to the envelope plus push content`() {
        val push =
            PushContent(
                title = "Full title",
                body = "Full body",
                media = InboxMedia("https://example.com/i.png", "png"),
                actions =
                    listOf(
                        InboxAction(
                            "shop",
                            "Shop",
                            InboxDestination(InboxDestinationType.OPEN_URL, "https://example.com"),
                        ),
                    ),
                customData = mapOf("k" to "v"),
                badge = 3,
                receivedAt = 1_700_000_005_000L,
            )

        val page = fetchOnePage(message(InboxContent.Push(push)))
        val map = (page["messages"] as List<Map<String, Any?>>).single()

        assertEquals("next", page["nextCursor"])
        assertEquals("msg-1", map["id"])
        assertEquals("Row title", map["title"])
        assertEquals("Row body", map["body"])
        assertEquals("https://example.com/t.png", map["thumbnailUrl"])
        assertEquals(
            mapOf("type" to "deep_link", "url" to "app://home"),
            map["defaultDestination"],
        )
        assertEquals(1_700_000_000_000L, map["sentAt"])
        assertEquals("captured", map["delivery"])
        assertEquals(mapOf("isRead" to true, "isArchived" to false), map["state"])
        assertEquals(mapOf("message_id" to "abc"), map["attribution"])
        assertEquals(false, map.containsKey("collapseId"))
        assertEquals(false, map.containsKey("type"))

        val content = map["content"] as Map<String, Any?>
        assertEquals("push", content["type"])
        assertEquals("Full title", content["title"])
        assertEquals("Full body", content["body"])
        assertEquals(mapOf("url" to "https://example.com/i.png", "type" to "png"), content["media"])
        assertEquals(
            listOf(
                mapOf(
                    "id" to "shop",
                    "label" to "Shop",
                    "destination" to mapOf("type" to "open_url", "url" to "https://example.com"),
                ),
            ),
            content["actions"],
        )
        assertEquals(mapOf("k" to "v"), content["customData"])
        assertEquals(
            mapOf(
                "apsBadge" to null,
                "config" to null,
                "value" to null,
                "notificationCount" to 3,
            ),
            content["badge"],
        )
        assertEquals(1_700_000_005_000L, content["receivedAt"])
    }

    @Suppress("UNCHECKED_CAST")
    @Test
    fun `a push without media or badge maps them to null`() {
        val push = PushContent(null, null, null, emptyList(), emptyMap(), null, 1L)

        val page = fetchOnePage(message(InboxContent.Push(push)))
        val content = ((page["messages"] as List<Map<String, Any?>>).single())["content"] as Map<String, Any?>

        assertEquals(null, content["media"])
        assertEquals(null, content["badge"])
        assertEquals(emptyList<Any>(), content["actions"])
    }

    @Suppress("UNCHECKED_CAST")
    @Test
    fun `unknown content keeps its raw type and json`() {
        val page = fetchOnePage(message(InboxContent.Unknown("coupon", "{\"code\":\"X\"}")))
        val content = ((page["messages"] as List<Map<String, Any?>>).single())["content"] as Map<String, Any?>

        assertEquals(
            mapOf("type" to "unknown", "rawType" to "coupon", "json" to "{\"code\":\"X\"}"),
            content,
        )
    }

    @Test
    fun `an invalid cursor failure maps to the stale cursor code`() {
        every { KlaviyoInbox.fetchPage(any(), any<InboxPageCallback>()) } answers {
            arg<InboxPageCallback>(1)
                .onResult(InboxResult.Failure(InboxException.InvalidCursor("stale", null)))
        }
        var result: InboxBridgeResult<Map<String, Any?>>? = null

        InboxBridge.fetchPage(20, "old", null, null) { result = it }

        assertEquals(
            InboxErrorCodes.INVALID_CURSOR,
            (result as InboxBridgeResult.Failure).code,
        )
    }

    private fun captureQuery(): MutableList<InboxQuery> {
        val queries = mutableListOf<InboxQuery>()
        every { KlaviyoInbox.fetchPage(any(), any<InboxPageCallback>()) } answers {
            queries.add(firstArg())
        }
        return queries
    }

    private fun captureCountTypes(): MutableList<Set<InboxMessageType>?> {
        val seen = mutableListOf<Set<InboxMessageType>?>()
        every {
            KlaviyoInbox.fetchUnreadCount(any(), any<InboxCountCallback>())
        } answers { seen.add(firstArg()) }
        return seen
    }

    private fun captureClearTypes(): MutableList<Set<InboxMessageType>?> {
        val seen = mutableListOf<Set<InboxMessageType>?>()
        every {
            KlaviyoInbox.clearAll(any(), any<InboxClearCallback>())
        } answers { seen.add(firstArg()) }
        return seen
    }

    private fun captureBulkFilters(): MutableList<InboxFilter> {
        val seen = mutableListOf<InboxFilter>()
        every {
            KlaviyoInbox.updateMessageState(
                any<InboxStateChange>(),
                any<InboxFilter>(),
                any<InboxCountCallback>(),
            )
        } answers { seen.add(secondArg()) }
        return seen
    }

    private fun <T> failureCode(call: ((InboxBridgeResult<T>) -> Unit) -> Unit): String {
        var result: InboxBridgeResult<T>? = null
        call { result = it }
        return (result as InboxBridgeResult.Failure).code
    }

    @Test
    fun `fetchPage passes types through to the query`() {
        val queries = captureQuery()

        InboxBridge.fetchPage(20, null, null, null, listOf("push", "unknown")) { }

        assertEquals(setOf(InboxMessageType.PUSH, InboxMessageType.UNKNOWN), queries.single().types)
    }

    @Test
    fun `fetchPage with null types queries every type`() {
        val queries = captureQuery()

        InboxBridge.fetchPage(20, null, null, null, null) { }

        assertEquals(null, queries.single().types)
    }

    @Test
    fun `fetchPage with empty types queries an empty set`() {
        val queries = captureQuery()

        InboxBridge.fetchPage(20, null, null, null, emptyList<String>()) { }

        assertEquals(emptySet<InboxMessageType>(), queries.single().types)
    }

    @Test
    fun `fetchPage with an unknown type is invalid arguments and does not reach native`() {
        val queries = captureQuery()

        val code =
            failureCode<Map<String, Any?>> { done ->
                InboxBridge.fetchPage(20, null, null, null, listOf("coupon"), done)
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(queries.isEmpty())
    }

    @Test
    fun `fetchPage with a non-string type is invalid arguments and does not reach native`() {
        val queries = captureQuery()

        val code =
            failureCode<Map<String, Any?>> { done ->
                InboxBridge.fetchPage(20, null, null, null, listOf(5), done)
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(queries.isEmpty())
    }

    @Test
    fun `fetchPage with an unknown read filter is invalid arguments and does not reach native`() {
        val queries = captureQuery()

        val code =
            failureCode<Map<String, Any?>> { done ->
                InboxBridge.fetchPage(20, null, "bogus", null, null, done)
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(queries.isEmpty())
    }

    @Test
    fun `fetchPage with an unknown archive filter is invalid arguments and does not reach native`() {
        val queries = captureQuery()

        val code =
            failureCode<Map<String, Any?>> { done ->
                InboxBridge.fetchPage(20, null, null, "bogus", null, done)
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(queries.isEmpty())
    }

    @Test
    fun `updateMessageState with an unknown state is invalid arguments`() {
        val code = failureCode<Boolean> { done -> InboxBridge.updateMessageState("m1", "bogus", done) }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
    }

    @Test
    fun `updateMessageStatesByIds with an unknown state is invalid arguments`() {
        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStatesByIds("bogus", listOf("m1"), done)
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
    }

    @Test
    fun `fetchUnreadCount passes types null and empty through`() {
        val seen = captureCountTypes()

        InboxBridge.fetchUnreadCount(listOf("push")) { }
        InboxBridge.fetchUnreadCount(null) { }
        InboxBridge.fetchUnreadCount(emptyList<String>()) { }

        assertEquals(
            listOf<Set<InboxMessageType>?>(
                setOf(InboxMessageType.PUSH),
                null,
                emptySet(),
            ),
            seen,
        )
    }

    @Test
    fun `fetchUnreadCount with an unknown type is invalid arguments`() {
        val seen = captureCountTypes()

        val code = failureCode<Int> { done -> InboxBridge.fetchUnreadCount(listOf("nope"), done) }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `clearAll passes types null and empty through`() {
        val seen = captureClearTypes()

        InboxBridge.clearAll(listOf("unknown")) { }
        InboxBridge.clearAll(null) { }
        InboxBridge.clearAll(emptyList<String>()) { }

        assertEquals(
            listOf<Set<InboxMessageType>?>(
                setOf(InboxMessageType.UNKNOWN),
                null,
                emptySet(),
            ),
            seen,
        )
    }

    @Test
    fun `clearAll with an unknown type is invalid arguments`() {
        val seen = captureClearTypes()

        val code = failureCode<Int> { done -> InboxBridge.clearAll(listOf("PUSH"), done) }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `the bulk filter passes types null and empty through`() {
        val seen = captureBulkFilters()
        val base = mapOf("readFilter" to "unread", "archiveFilter" to "all")

        InboxBridge.updateMessageStates("read", base + ("types" to listOf("push"))) { }
        InboxBridge.updateMessageStates("read", base) { }
        InboxBridge.updateMessageStates("read", base + ("types" to emptyList<String>())) { }

        assertEquals(
            listOf<Set<InboxMessageType>?>(setOf(InboxMessageType.PUSH), null, emptySet()),
            seen.map { it.types },
        )
        assertEquals(InboxReadFilter.UNREAD, seen.first().readFilter)
        assertEquals(InboxArchiveFilter.ALL, seen.first().archiveFilter)
    }

    @Test
    fun `the bulk filter with an unknown type is invalid arguments`() {
        val seen = captureBulkFilters()

        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "read",
                    mapOf("readFilter" to "all", "archiveFilter" to "all", "types" to listOf("x")),
                    done,
                )
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `the bulk filter with a non-list types is invalid arguments`() {
        val seen = captureBulkFilters()

        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "read",
                    mapOf("readFilter" to "all", "archiveFilter" to "all", "types" to "push"),
                    done,
                )
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `the bulk update with an unknown state is invalid arguments`() {
        val seen = captureBulkFilters()

        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "bogus",
                    mapOf("readFilter" to "all", "archiveFilter" to "all"),
                    done,
                )
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `the bulk update with a null filter is invalid arguments`() {
        val seen = captureBulkFilters()

        val code = failureCode<Int> { done -> InboxBridge.updateMessageStates("read", null, done) }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, code)
        assertTrue(seen.isEmpty())
    }

    @Test
    fun `the bulk filter with an unknown read or archive filter is invalid arguments`() {
        val seen = captureBulkFilters()

        val badRead =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "read",
                    mapOf("readFilter" to "bogus", "archiveFilter" to "all"),
                    done,
                )
            }
        val badArchive =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "read",
                    mapOf("readFilter" to "all", "archiveFilter" to "bogus"),
                    done,
                )
            }

        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, badRead)
        assertEquals(InboxErrorCodes.INVALID_ARGUMENTS, badArchive)
        assertTrue(seen.isEmpty())
    }

    private fun missingModule() = MissingKlaviyoModule("inbox")

    @Test
    fun `fetchPage reports INBOX_UNAVAILABLE when no provider is registered`() {
        every { KlaviyoInbox.fetchPage(any(), any<InboxPageCallback>()) } throws missingModule()

        val code =
            failureCode<Map<String, Any?>> { done ->
                InboxBridge.fetchPage(20, null, null, null, null, done)
            }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `fetchUnreadCount reports INBOX_UNAVAILABLE when no provider is registered`() {
        every { KlaviyoInbox.fetchUnreadCount(any(), any<InboxCountCallback>()) } throws missingModule()

        val code = failureCode<Int> { done -> InboxBridge.fetchUnreadCount(null, done) }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `updateMessageState reports INBOX_UNAVAILABLE when no provider is registered`() {
        every {
            KlaviyoInbox.updateMessageState(any<String>(), any(), any<InboxUpdateCallback>())
        } throws missingModule()

        val code = failureCode<Boolean> { done -> InboxBridge.updateMessageState("m1", "read", done) }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `trackMessageClick reports INBOX_UNAVAILABLE when no provider is registered`() {
        every {
            KlaviyoInbox.trackMessageClick(any<String>(), any(), any(), any<InboxUpdateCallback>())
        } throws missingModule()

        val code = failureCode<Boolean> { done -> InboxBridge.trackMessageClick("m1", null, null, done) }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `updateMessageStates reports INBOX_UNAVAILABLE when no provider is registered`() {
        every {
            KlaviyoInbox.updateMessageState(
                any<InboxStateChange>(),
                any<InboxFilter>(),
                any<InboxCountCallback>(),
            )
        } throws missingModule()

        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStates(
                    "read",
                    mapOf("readFilter" to "all", "archiveFilter" to "all"),
                    done,
                )
            }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `updateMessageStatesByIds reports INBOX_UNAVAILABLE when no provider is registered`() {
        every {
            KlaviyoInbox.updateMessageState(
                any<InboxStateChange>(),
                any<List<String>>(),
                any<InboxCountCallback>(),
            )
        } throws missingModule()

        val code =
            failureCode<Int> { done ->
                InboxBridge.updateMessageStatesByIds("read", listOf("m1"), done)
            }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `clearAll reports INBOX_UNAVAILABLE when no provider is registered`() {
        every { KlaviyoInbox.clearAll(any(), any<InboxClearCallback>()) } throws missingModule()

        val code = failureCode<Int> { done -> InboxBridge.clearAll(null, done) }

        assertEquals(InboxErrorCodes.UNAVAILABLE, code)
    }

    @Test
    fun `the enabled build reports the module as available`() {
        assert(InboxBridge.IS_AVAILABLE)
    }
}
