package moe.shizuku.manager.adb

import org.junit.Assert.assertEquals
import org.junit.Test

class AdbMdnsHostTest {

    @Test
    fun connectHost_blankFallsBackToLoopback() {
        assertEquals(AdbMdns.LOOPBACK_HOST, AdbMdns.connectHost(null))
        assertEquals(AdbMdns.LOOPBACK_HOST, AdbMdns.connectHost(""))
        assertEquals(AdbMdns.LOOPBACK_HOST, AdbMdns.connectHost("   "))
    }

    @Test
    fun connectHost_keepsResolvedLanAddress() {
        assertEquals("192.168.1.8", AdbMdns.connectHost("192.168.1.8"))
    }
}
