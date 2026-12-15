'use strict';

/**
 * Compatibilita' OpenAI: migrazione dai modelli GPT-4.x (spenti il 14 gen 2027)
 * a gpt-6-luna.
 *
 * Variabili d'ambiente (tutte opzionali):
 *   OPENAI_MODEL              modello (default: gpt-6-luna)
 *   OPENAI_REASONING_EFFORT   none|low|medium|high|xhigh|max (default: none)
 *   OPENAI_LEGACY_REMAP       "off" per NON rimappare i nomi GPT-4.x
 */

const CURRENT_OPENAI_MODEL = 'gpt-6-luna';
const LEGACY_MODEL_RE = /^(gpt-4o|gpt-4o-mini|gpt-4\.1|gpt-4\.1-mini|gpt-4\.1-nano|gpt-4-turbo|gpt-4|gpt-3\.5-turbo)(-\d{4}-\d{2}-\d{2})?$/i;
const REASONING_VALUES = ['none', 'low', 'medium', 'high', 'xhigh', 'max'];

function isLegacyOpenAiModel(model) {
  return Boolean(model) && LEGACY_MODEL_RE.test(String(model).trim());
}

function isGpt6Model(model) {
  return Boolean(model) && /^gpt-6/i.test(String(model).trim());
}

function resolveOpenAiModel(model) {
  const name = String(model || '').trim();
  if (!name) return CURRENT_OPENAI_MODEL;
  if (String(process.env.OPENAI_LEGACY_REMAP || '').trim().toLowerCase() === 'off') return name;
  return isLegacyOpenAiModel(name) ? CURRENT_OPENAI_MODEL : name;
}

/** Modello configurato in OPENAI_MODEL, mai un nome legacy. */
function getConfiguredModel() {
  return resolveOpenAiModel(process.env.OPENAI_MODEL);
}

function configuredReasoningEffort() {
  const v = String(process.env.OPENAI_REASONING_EFFORT || '').trim().toLowerCase();
  return REASONING_VALUES.includes(v) ? v : 'none';
}

const rejectedParams = new Map();
function rejectedFor(model) {
  if (!rejectedParams.has(model)) rejectedParams.set(model, new Set());
  return rejectedParams.get(model);
}

function adaptChatParams(params) {
  const model = resolveOpenAiModel(params.model);
  const out = { ...params, model };
  if (isGpt6Model(model)) {
    if (out.max_tokens !== undefined && out.max_completion_tokens === undefined) {
      out.max_completion_tokens = out.max_tokens;
    }
    delete out.max_tokens;
    const hasTools = Array.isArray(out.tools) && out.tools.length > 0;
    if (hasTools) out.reasoning_effort = 'none';
    else if (out.reasoning_effort === undefined) out.reasoning_effort = configuredReasoningEffort();
  }
  for (const p of rejectedFor(model)) delete out[p];
  return out;
}

const SWAPPABLE = { max_tokens: 'max_completion_tokens', max_completion_tokens: 'max_tokens' };

function rejectedParam(err, params) {
  if (!err || err.status !== 400) return null;
  if (err.param && err.param in params) return err.param;
  const msg = String(err.message || '');
  for (const key of Object.keys(params)) {
    if (key === 'model' || key === 'messages') continue;
    if (new RegExp('\\b' + key + '\\b').test(msg)) return key;
  }
  return null;
}

/**
 * client.chat.completions.create con adattamento a GPT-6 e retry mirato se
 * l'API rifiuta un parametro. `client` e' l'istanza dell'SDK `openai`.
 */
async function createChat(client, params) {
  let current = adaptChatParams(params);
  let lastErr;
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      return await client.chat.completions.create(current);
    } catch (err) {
      lastErr = err;
      const param = rejectedParam(err, current);
      if (!param) throw err;
      const next = { ...current };
      delete next[param];
      const swapTo = SWAPPABLE[param];
      if (swapTo && current[param] !== undefined && next[swapTo] === undefined) next[swapTo] = current[param];
      else rejectedFor(String(current.model)).add(param);
      console.warn('[openai-compat] ' + current.model + ': parametro "' + param + '" rifiutato, riprovo senza');
      current = next;
    }
  }
  throw lastErr;
}

function resetRejectedParams() {
  rejectedParams.clear();
}

module.exports = {
  CURRENT_OPENAI_MODEL,
  isLegacyOpenAiModel,
  isGpt6Model,
  resolveOpenAiModel,
  getConfiguredModel,
  adaptChatParams,
  createChat,
  resetRejectedParams,
};
