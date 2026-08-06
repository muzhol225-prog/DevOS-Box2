// BOX-02-03: Decision Gateway — Ed25519 verification over the RFC 8785 JCS canonical form.
// This module never reads or imports a private key.
import { readFileSync } from 'node:fs';
import { createPublicKey, verify as cryptoVerify } from 'node:crypto';
import canonicalize from 'canonicalize';
import { assertValidDecisionPayload, buildCanonicalPayload } from './payload.js';

const SIGNATURE_FORMAT = /^ed25519:([A-Za-z0-9+/]+=*):([0-9]+)$/;

// Verifies a DECISION payload against its stored "ed25519:<base64>:<schema_version>" signature.
export function verifyDecision(
  source: Record<string, unknown>,
  signature: string,
  publicKeyPath: string,
): boolean {
  assertValidDecisionPayload(source);
  const canonicalPayload = buildCanonicalPayload(source);

  const match = SIGNATURE_FORMAT.exec(signature);
  if (!match) {
    return false;
  }
  const [, base64Signature] = match;

  const canonicalJson = canonicalize(canonicalPayload);
  if (canonicalJson === undefined) {
    throw new Error('Failed to canonicalize DecisionPayload');
  }

  const publicKeyPem = readFileSync(publicKeyPath, 'utf8');
  const publicKey = createPublicKey({ key: publicKeyPem, format: 'pem', type: 'spki' });

  const signatureBytes = Buffer.from(base64Signature, 'base64');

  return cryptoVerify(null, Buffer.from(canonicalJson, 'utf8'), publicKey, signatureBytes);
}
