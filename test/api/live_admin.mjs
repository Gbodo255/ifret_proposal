// Crée (ou remet à neuf) un membre de l'équipe pour le test en direct : rôle limité à
// `kyc.review`, mot de passe et TOTP connus. Il sert à approuver le dossier du transporteur
// dans backend_live_test.dart. Développement local seulement.
//
// À lancer depuis le dossier du serveur, après `npm run build` :
//   cd ../ifret_backend_v2
//   node --env-file=.env ../ifret_proposal/test/api/live_admin.mjs
// Il affiche les --dart-define à ajouter à la commande du test.
import { createRequire } from 'node:module';
import { randomBytes } from 'node:crypto';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.cwd();
const require = createRequire(resolve(root, 'package.json'));
const backend = (path) => import(pathToFileURL(resolve(root, path)).href);

const { encrypt, parseAesKey } = await backend('dist/common/security/aes-gcm.js');
const { hashPassword } = await backend('dist/common/security/passwords.js');
const { Client } = require('pg');

if (!process.env.DATABASE_URL || !process.env.ADMIN_TOTP_ENCRYPTION_KEY) {
  console.error('DATABASE_URL et ADMIN_TOTP_ENCRYPTION_KEY sont requis (--env-file=.env).');
  process.exit(1);
}

const email = 'mobile-live@i-fret.test';
const password = 'Live-test-mobile-1';
const role = 'MOBILE_LIVE_TEST';

// Secret TOTP en base32 (RFC 4648, sans remplissage), comme otplib.
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
let bits = '';
for (const byte of randomBytes(20)) bits += byte.toString(2).padStart(8, '0');
const secret = bits.match(/.{5}/g).map((b) => alphabet[parseInt(b, 2)]).join('');

const db = new Client({ connectionString: process.env.DATABASE_URL });
await db.connect();
try {
  const { rows } = await db.query(
    `INSERT INTO admin_roles (id, code, name_key, permissions, updated_at)
     VALUES (gen_random_uuid(), $1, 'role.mobile_live_test', $2, now())
     ON CONFLICT (code) DO UPDATE SET permissions = EXCLUDED.permissions, updated_at = now()
     RETURNING id`,
    [role, ['kyc.review']],
  );
  await db.query(
    `INSERT INTO admin_users (id, email, full_name, role_id, status, password_hash, totp_secret_encrypted, totp_enabled_at, updated_at)
     VALUES (gen_random_uuid(), $1, 'Test mobile en direct', $2, 'ACTIVE', $3, $4, now(), now())
     ON CONFLICT (email) DO UPDATE SET role_id = EXCLUDED.role_id, status = 'ACTIVE', password_hash = EXCLUDED.password_hash,
       totp_secret_encrypted = EXCLUDED.totp_secret_encrypted, totp_enabled_at = now(), failed_login_count = 0, locked_until = NULL, updated_at = now()`,
    [email, rows[0].id, await hashPassword(password), encrypt(parseAesKey(process.env.ADMIN_TOTP_ENCRYPTION_KEY), secret)],
  );
} finally {
  await db.end();
}

console.log(`--dart-define=ADMIN_EMAIL=${email} --dart-define=ADMIN_PASSWORD=${password} --dart-define=ADMIN_TOTP_SECRET=${secret}`);
