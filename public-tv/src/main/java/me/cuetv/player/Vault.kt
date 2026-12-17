package me.cuetv.player

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class Vault(context: Context, name: String = "source") {
    private val file = context.noBackupFilesDir.resolve("$name.bin")
    private val alias = "me.cuetv.player.$name"
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(alias, null) as? SecretKey ?: KeyGenerator
            .getInstance("AES", "AndroidKeyStore").apply {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or
                    KeyProperties.PURPOSE_DECRYPT).setBlockModes("GCM")
                    .setEncryptionPaddings("NoPadding").build())
            }.generateKey()
    }
    fun write(record: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        check(cipher.iv.size == 12)
        val temp = file.resolveSibling(file.nameWithoutExtension + ".tmp")
        try {
            temp.writeBytes(cipher.iv + cipher.doFinal(record.toByteArray()))
            check(temp.renameTo(file))
        } finally { temp.delete() }
    }
    fun read(): String? {
        if (!file.exists()) return null
        val bytes = file.readBytes()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
    }
    fun clear() {
        check(!file.exists() || file.delete())
        file.resolveSibling(file.nameWithoutExtension + ".tmp").delete()
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias)
    }
}
