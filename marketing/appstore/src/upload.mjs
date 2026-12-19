// Uploads marketing/appstore/<set>/*.png to App Store Connect as the en-US
// screenshots of iOS version 1.0 (docs: App Store Connect API, "Uploading
// assets": reserve → PUT the parts → commit with the MD5 → wait for COMPLETE).
//
//   ASC_KEY_ID=… ASC_ISSUER_ID=… node marketing/appstore/src/upload.mjs iphone
//   ASC_KEY_ID=… ASC_ISSUER_ID=… node marketing/appstore/src/upload.mjs ipad
//
// The set's screenshots are replaced: whatever is in it first is deleted, then
// the files go up in name order (01-…, 02-…), which is the order the store
// shows. Nothing is submitted.
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { asc, all } from '../../../tools/appstore/asc.mjs';

const APP_ID = '6816335697';
const VERSION = '1.0';
const LOCALE = 'en-US';
// 6.9" iPhone (1320 x 2868) is the APP_IPHONE_67 slot; 13" iPad (2064 x 2752)
// is APP_IPAD_PRO_3GEN_129.
const TYPES = { iphone: 'APP_IPHONE_67', ipad: 'APP_IPAD_PRO_3GEN_129' };

const set = process.argv[2];
if (!TYPES[set]) throw new Error(`usage: upload.mjs ${Object.keys(TYPES).join('|')}`);
const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', set);
const files = fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort();
if (!files.length) throw new Error(`no PNGs in ${dir}`);

const versions = await all(`/v1/apps/${APP_ID}/appStoreVersions?filter[platform]=IOS&filter[versionString]=${VERSION}`);
if (versions.length !== 1) throw new Error(`expected one iOS ${VERSION} version, got ${versions.length}`);
const version = versions[0];
console.log(`version ${VERSION}: ${version.attributes.appStoreState}`);
const locs = await all(`/v1/appStoreVersions/${version.id}/appStoreVersionLocalizations`);
const loc = locs.find((l) => l.attributes.locale === LOCALE);
if (!loc) throw new Error(`no ${LOCALE} localization`);

const sets = await all(`/v1/appStoreVersionLocalizations/${loc.id}/appScreenshotSets`);
let shotSet = sets.find((s) => s.attributes.screenshotDisplayType === TYPES[set]);
if (!shotSet) {
  shotSet = (await asc('POST', '/v1/appScreenshotSets', { data: {
    type: 'appScreenshotSets',
    attributes: { screenshotDisplayType: TYPES[set] },
    relationships: { appStoreVersionLocalization: { data: { type: 'appStoreVersionLocalizations', id: loc.id } } },
  } })).data;
  console.log(`created ${TYPES[set]} set ${shotSet.id}`);
}
for (const old of await all(`/v1/appScreenshotSets/${shotSet.id}/appScreenshots`)) {
  await asc('DELETE', `/v1/appScreenshots/${old.id}`);
  console.log(`deleted old ${old.attributes.fileName}`);
}

for (const name of files) {
  const bytes = fs.readFileSync(path.join(dir, name));
  const shot = (await asc('POST', '/v1/appScreenshots', { data: {
    type: 'appScreenshots',
    attributes: { fileName: name, fileSize: bytes.length },
    relationships: { appScreenshotSet: { data: { type: 'appScreenshotSets', id: shotSet.id } } },
  } })).data;
  for (const op of shot.attributes.uploadOperations) {
    const headers = Object.fromEntries((op.requestHeaders || []).map((h) => [h.name, h.value]));
    const res = await fetch(op.url, { method: op.method, headers, body: bytes.subarray(op.offset, op.offset + op.length) });
    if (!res.ok) throw new Error(`${name}: part at ${op.offset} → ${res.status} ${await res.text()}`);
  }
  await asc('PATCH', `/v1/appScreenshots/${shot.id}`, { data: {
    type: 'appScreenshots', id: shot.id,
    attributes: { uploaded: true, sourceFileChecksum: crypto.createHash('md5').update(bytes).digest('hex') },
  } });
  let state;
  for (let i = 0; i < 40; i++) {
    state = (await asc('GET', `/v1/appScreenshots/${shot.id}`)).data.attributes.assetDeliveryState;
    if (state?.state === 'COMPLETE' || state?.state === 'FAILED') break;
    await new Promise((r) => setTimeout(r, 3000));
  }
  const errs = (state?.errors || []).map((e) => `${e.code}: ${e.description}`).join('; ');
  console.log(`${name}: ${state?.state}${errs ? ` (${errs})` : ''}`);
  if (state?.state !== 'COMPLETE') process.exitCode = 1;
}

const final = await all(`/v1/appScreenshotSets/${shotSet.id}/appScreenshots`);
console.log(`${TYPES[set]}: ${final.map((s) => `${s.attributes.fileName}=${s.attributes.assetDeliveryState?.state}`).join(', ')}`);
