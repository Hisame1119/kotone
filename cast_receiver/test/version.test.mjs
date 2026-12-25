import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

test('every file is requested with the same version', () => {
  const versions = [];
  for (const name of ['index.html', 'demo.html', 'receiver.js', 'session.js', 'view.js']) {
    const text = readFileSync(new URL(`../${name}`, import.meta.url), 'utf8');
    for (const [, version] of text.matchAll(/(?:from '\.\/|(?:src|href)=")[\w.]+\.(?:js|css)(?:\?v=(\d+))?['"]/g)) versions.push(version);
  }
  assert.ok(versions.length >= 9);
  assert.equal(new Set(versions).size, 1);
  assert.ok(versions[0]);
});
