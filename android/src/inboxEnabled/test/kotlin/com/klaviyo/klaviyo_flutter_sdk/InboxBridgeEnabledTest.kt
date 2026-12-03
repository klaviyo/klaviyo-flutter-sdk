package com.klaviyo.klaviyo_flutter_sdk

import com.klaviyo.core.Registry
import com.klaviyo.core.config.Log
import com.klaviyo.inbox.InboxChangeListener
import com.klaviyo.inbox.InboxException
import com.klaviyo.inbox.InboxResult
import com.klaviyo.inbox.InboxUpdateCallback
import com.klaviyo.inbox.KlaviyoInbox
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
 * Tests for the inbox-enabled bridge's change observer, compiled only when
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

    @Test
    fun `the enabled build reports the module as available`() {
        assert(InboxBridge.IS_AVAILABLE)
    }
}
