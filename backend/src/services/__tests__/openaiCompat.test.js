'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const compat = require('../openaiCompat');

function reset() {
  for (const k of ['OPENAI_MODEL', 'OPENAI_REASONING_EFFORT', 'OPENAI_LEGACY_REMAP']) delete process.env[k];
  compat.resetRejectedParams();
}

test('i nomi GPT-4.x diventano gpt-6-luna', () => {
  reset();
  for (const m of ['gpt-4o', 'gpt-4o-mini', 'gpt-4.1-mini', 'gpt-4o-mini-2024-07-18']) {
    assert.equal(compat.resolveOpenAiModel(m), 'gpt-6-luna', m);
  }
  assert.equal(compat.getConfiguredModel(), 'gpt-6-luna');
  process.env.OPENAI_MODEL = 'gpt-4o-mini';
  assert.equal(compat.getConfiguredModel(), 'gpt-6-luna');
  process.env.OPENAI_MODEL = 'gpt-6-sol';
  assert.equal(compat.getConfiguredModel(), 'gpt-6-sol');
  process.env.OPENAI_LEGACY_REMAP = 'off';
  assert.equal(compat.resolveOpenAiModel('gpt-4o-mini'), 'gpt-4o-mini');
});

test('adaptChatParams converte max_tokens e imposta reasoning none', () => {
  reset();
  const out = compat.adaptChatParams({ model: 'gpt-4o-mini', temperature: 0.3, max_tokens: 80, messages: [] });
  assert.equal(out.model, 'gpt-6-luna');
  assert.equal(out.max_completion_tokens, 80);
  assert.equal(out.max_tokens, undefined);
  assert.equal(out.reasoning_effort, 'none');
});

test('createChat riprova senza il parametro rifiutato e lo ricorda', async () => {
  reset();
  const calls = [];
  const client = {
    chat: {
      completions: {
        create: async (p) => {
          calls.push(p);
          if ('temperature' in p) {
            const e = new Error("Unsupported parameter: 'temperature'");
            e.status = 400;
            e.param = 'temperature';
            throw e;
          }
          return { choices: [{ message: { content: 'ok' } }] };
        },
      },
    },
  };
  const r = await compat.createChat(client, { model: 'gpt-6-luna', temperature: 0.3, max_tokens: 80, messages: [] });
  assert.equal(r.choices[0].message.content, 'ok');
  assert.equal(calls.length, 2);
  assert.equal('temperature' in calls[1], false);
  await compat.createChat(client, { model: 'gpt-6-luna', temperature: 0.3, messages: [] });
  assert.equal(calls.length, 3, 'nessun nuovo retry');
});

test('createChat rilancia gli errori non legati ai parametri', async () => {
  reset();
  let n = 0;
  const client = {
    chat: { completions: { create: async () => { n += 1; const e = new Error('Incorrect API key'); e.status = 401; throw e; } } },
  };
  await assert.rejects(() => compat.createChat(client, { model: 'gpt-6-luna', messages: [] }), /Incorrect API key/);
  assert.equal(n, 1);
});
