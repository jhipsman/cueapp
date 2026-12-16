// Same fixed test vector as PairingTest. This tests the JS actually shipped in the APK.
const assert = require('node:assert/strict')
const sjcl = require('../build/phone/sjcl.js')
const iv=sjcl.codec.hex.toBits('02'.repeat(12))
const aes=new sjcl.cipher.aes(sjcl.codec.hex.toBits('01'.repeat(32)))
const data=sjcl.codec.utf8String.toBits('{"kind":"d","profile":"Home"}')
const encrypted=sjcl.mode.gcm.encrypt(aes,data,iv,[],128)
assert.equal(sjcl.codec.hex.fromBits(iv.concat(encrypted)), '0202020202020202020202027cf4a2202433e3c7f1a89ee47ed7b0ddc4dcbd8ac98baf39b2ea85d905cb045435c27b281d513fa3f5a53dd491')
