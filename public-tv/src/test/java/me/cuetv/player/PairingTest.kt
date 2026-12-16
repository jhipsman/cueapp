package me.cuetv.player

import org.junit.Assert.*
import org.junit.Test

class PairingTest {
    private val key = ByteArray(32) { 1 }
    private val envelope = "0202020202020202020202027cf4a2202433e3c7f1a89ee47ed7b0ddc4dcbd8ac98baf39b2ea85d905cb045435c27b281d513fa3f5a53dd491"

    @Test fun acceptsPhoneEnvelope() {
        assertEquals("""{"kind":"d","profile":"Home"}""", decryptSetup(key, envelope))
    }
    @Test fun rejectsChangedTag() {
        assertThrows(java.security.GeneralSecurityException::class.java) {
            decryptSetup(key, envelope.dropLast(1) + "0")
        }
    }
    @Test fun rejectsTruncatedMessage() {
        assertThrows(IllegalArgumentException::class.java) { decryptSetup(key, "00") }
    }
}
