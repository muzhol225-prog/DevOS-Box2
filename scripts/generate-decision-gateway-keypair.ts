// BOX-02-03: generates an Ed25519 key pair for the Decision Gateway.
// Usage: npx tsx scripts/generate-decision-gateway-keypair.ts <private-key-output-path>
// The private key is written ONLY to the path given as an argument (must be outside the repo
// for production use). The public key is always written to config/decision-gateway-public-key.pem.
import { writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { mkdirSync } from 'node:fs';
import { generateKeyPairSync } from 'node:crypto';

function main(): void {
  const privateKeyPathArg = process.argv[2];
  if (!privateKeyPathArg) {
    console.error('Usage: generate-decision-gateway-keypair.ts <private-key-output-path>');
    process.exit(1);
  }

  const privateKeyPath = resolve(privateKeyPathArg);
  const publicKeyPath = resolve('config/decision-gateway-public-key.pem');

  const { privateKey, publicKey } = generateKeyPairSync('ed25519');

  const privateKeyPem = privateKey.export({ format: 'pem', type: 'pkcs8' }) as string;
  const publicKeyPem = publicKey.export({ format: 'pem', type: 'spki' }) as string;

  mkdirSync(dirname(privateKeyPath), { recursive: true });
  mkdirSync(dirname(publicKeyPath), { recursive: true });

  writeFileSync(privateKeyPath, privateKeyPem, { mode: 0o400 });
  writeFileSync(publicKeyPath, publicKeyPem);

  console.log(`Private key written to: ${privateKeyPath}`);
  console.log(`Public key written to: ${publicKeyPath}`);
}

main();
