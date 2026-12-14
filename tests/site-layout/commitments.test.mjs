// 約束の値の正本（site/_data/commitments.js）と、t の絞りの claim.* の埋め（eleventy.config.mjs）の試験。
import test from 'node:test';
import assert from 'node:assert/strict';
import { fillClaimText, translateText } from '../../eleventy.config.mjs';
import commitments from '../../site/_data/commitments.js';
import i18n from '../../site/_data/i18n.js';

test('fillClaimText は {名前} を正本の値で埋める', () => {
  assert.equal(fillClaimText('営業日 {inquiryReplyBusinessHours} 時間', { inquiryReplyBusinessHours: 24 }, 'claim.x'), '営業日 24 時間');
});

test('fillClaimText は正本に無い名前で例外（鍵と名前を含む）', () => {
  assert.throws(() => fillClaimText('{nope}', {}, 'claim.x'), (e) => /nope/.test(e.message) && /claim\.x/.test(e.message));
});

test('fillClaimText は真偽の値を埋めない', () => {
  assert.throws(() => fillClaimText('{uptimeGuaranteed}', { uptimeGuaranteed: false }, 'claim.x'), /uptimeGuaranteed/);
});

for (const lang of ['en', 'ja']) {
  test(`${lang} の全ての claim.* は例外なく埋まり { が残らない`, () => {
    const keys = Object.keys(i18n[lang]).filter((k) => k.startsWith('claim.'));
    assert.ok(keys.length >= 5, 'claim.* が 5 つ以上ある');
    for (const key of keys) {
      const out = fillClaimText(i18n[lang][key], commitments, key);
      assert.ok(!out.includes('{') && !out.includes('}'), `${lang} ${key}: ${out}`);
    }
  });

  test(`${lang} の claim. 以外の鍵は t を通しても変わらない（{date} が残る）`, () => {
    const key = 'incidents.resolvedOn';
    assert.ok(i18n[lang][key].includes('{date}'));
    assert.equal(translateText(i18n, commitments, lang, key), i18n[lang][key]);
  });
}

test('t は claim.* を埋めて返す', () => {
  assert.match(translateText(i18n, commitments, 'ja', 'claim.inquiryReply'), /24/);
});

test('正本の 5 つの名前と値', () => {
  assert.deepEqual(commitments, {
    uptimeGuaranteed: false,
    inquiryReplyBusinessHours: 24,
    incidentRecordHours: 24,
    incidentRecordFrom: 'resolution',
    securityAckBusinessHours: 48,
  });
});
