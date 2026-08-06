// BOX-02-03: RFC 8032 §7.1 Ed25519 test vectors — TEST 1 (empty message) and TEST 2 (1-byte message).
// Verifies node:crypto Ed25519 against reference vectors, independent of canonicalize/payload logic.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createPrivateKey, createPublicKey, sign, verify, KeyObject } from 'node:crypto';

const PKCS8_ED25519_PREFIX = Buffer.from('302e020100300506032b657004220420', 'hex'); // 16 bytes
const SPKI_ED25519_PREFIX = Buffer.from('302a300506032b6570032100', 'hex'); // 12 bytes

function privateKeyFromSeed(seed32: Buffer): KeyObject {
  if (seed32.length !== 32) {
    throw new Error(`Ed25519 seed must be 32 bytes, got ${seed32.length}`);
  }
  const der = Buffer.concat([PKCS8_ED25519_PREFIX, seed32]);
  return createPrivateKey({ key: der, format: 'der', type: 'pkcs8' });
}

function publicKeyFromRaw(pub32: Buffer): KeyObject {
  if (pub32.length !== 32) {
    throw new Error(`Ed25519 public key must be 32 bytes, got ${pub32.length}`);
  }
  const der = Buffer.concat([SPKI_ED25519_PREFIX, pub32]);
  return createPublicKey({ key: der, format: 'der', type: 'spki' });
}

// Extracts the raw 32-byte public key from an SPKI-encoded public KeyObject (last 32 bytes of DER).
function rawPublicKeyOf(publicKey: KeyObject): Buffer {
  const der = publicKey.export({ format: 'der', type: 'spki' });
  return der.subarray(der.length - 32);
}

const TEST1 = {
  secretHex: '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
  publicHex: 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
  messageHex: '',
  signatureHex:
    'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b',
};

const TEST2 = {
  secretHex: '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb',
  publicHex: '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c',
  messageHex: '72',
  signatureHex:
    '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00',
};

test('RFC 8032 TEST 1 (empty message): public key derivation, sign, verify', () => {
  const secret = Buffer.from(TEST1.secretHex, 'hex');
  const expectedPublic = Buffer.from(TEST1.publicHex, 'hex');
  const expectedSignature = Buffer.from(TEST1.signatureHex, 'hex');
  const message = Buffer.from(TEST1.messageHex, 'hex');

  const privateKey = privateKeyFromSeed(secret);
  const derivedPublic = rawPublicKeyOf(createPublicKey(privateKey));
  assert.deepStrictEqual(derivedPublic, expectedPublic, 'derived public key must match TEST 1 PUBLIC KEY');

  const signature = sign(null, message, privateKey);
  assert.deepStrictEqual(signature, expectedSignature, 'signature must match TEST 1 SIGNATURE byte-for-byte');

  const publicKey = publicKeyFromRaw(expectedPublic);
  assert.strictEqual(verify(null, message, publicKey, expectedSignature), true);
});

test('RFC 8032 TEST 2 (1-byte message): public key derivation, sign, verify', () => {
  const secret = Buffer.from(TEST2.secretHex, 'hex');
  const expectedPublic = Buffer.from(TEST2.publicHex, 'hex');
  const expectedSignature = Buffer.from(TEST2.signatureHex, 'hex');
  const message = Buffer.from(TEST2.messageHex, 'hex');

  const privateKey = privateKeyFromSeed(secret);
  const derivedPublic = rawPublicKeyOf(createPublicKey(privateKey));
  assert.deepStrictEqual(derivedPublic, expectedPublic, 'derived public key must match TEST 2 PUBLIC KEY');

  const signature = sign(null, message, privateKey);
  assert.deepStrictEqual(signature, expectedSignature, 'signature must match TEST 2 SIGNATURE byte-for-byte');

  const publicKey = publicKeyFromRaw(expectedPublic);
  assert.strictEqual(verify(null, message, publicKey, expectedSignature), true);
});

test('RFC 8032 TEST 2: negative — flipped message bit fails verification', () => {
  const expectedPublic = Buffer.from(TEST2.publicHex, 'hex');
  const expectedSignature = Buffer.from(TEST2.signatureHex, 'hex');
  const tamperedMessage = Buffer.from('73', 'hex'); // 0x72 -> 0x73

  const publicKey = publicKeyFromRaw(expectedPublic);
  assert.strictEqual(verify(null, tamperedMessage, publicKey, expectedSignature), false);
});

test('RFC 8032 TEST 2: negative — flipped last signature byte fails verification', () => {
  const expectedPublic = Buffer.from(TEST2.publicHex, 'hex');
  const message = Buffer.from(TEST2.messageHex, 'hex');
  const tamperedSignature = Buffer.from(TEST2.signatureHex, 'hex');
  tamperedSignature[tamperedSignature.length - 1] ^= 0xff; // invert last byte's bits

  const publicKey = publicKeyFromRaw(expectedPublic);
  assert.strictEqual(verify(null, message, publicKey, tamperedSignature), false);
});
