/**
 * 0.9.76 P2: TTS reading replacement rules (Android lineTTSReplacements3
 * parity). Each rule replaces text before it is spoken / shared / speed-read.
 *
 * Serialization follows the Android TTS-RegEx.txt convention:
 *   - a rule beginning with '*' is a regular expression;
 *   - other rules are literal replacements (all occurrences);
 *   - a rule beginning with '#' is kept but disabled on import.
 */

export interface ReplaceRule {
  /** source text (UI shows it without the '*') */
  from: string;
  /** replacement */
  to: string;
  /** true = regular expression (`*` prefix on disk) */
  regex: boolean;
  /** false = kept but not applied */
  enabled: boolean;
}

/** Android TTS_REPLACEMENTS defaults (brackets/quotes -> space, punctuation
 *  -> '. ', it's -> it is, #bla disabled, Libre -> Libréra with $1). */
export const DEFAULT_TTS_RULES: ReplaceRule[] = [
  { from: '[()"«»*”“/\\[\\]]', to: ' ', regex: true, enabled: true },
  { from: '[?!:;–|—|―]', to: '. ', regex: true, enabled: true },
  { from: 'it’s', to: 'it is', regex: false, enabled: true },
  { from: '#bla', to: 'bla disabled', regex: false, enabled: false },
  { from: '(L|l)ibre.', to: '$1ibréra', regex: true, enabled: true }
];

export function defaultTtsRulesJson(): string {
  return JSON.stringify(DEFAULT_TTS_RULES);
}

export function parseReplaceRules(json: string): ReplaceRule[] {
  const out: ReplaceRule[] = [];
  if (typeof json !== 'string' || json.length === 0) {
    for (let i = 0; i < DEFAULT_TTS_RULES.length; i++) {
      out.push(cloneRule(DEFAULT_TTS_RULES[i]));
    }
    return out;
  }
  try {
    const raw: ReplaceRule[] = JSON.parse(json) as ReplaceRule[];
    if (!Array.isArray(raw)) {
      return parseReplaceRules('');
    }
    for (let i = 0; i < raw.length; i++) {
      const r = raw[i];
      if (r === undefined || typeof r.from !== 'string' || r.from.length === 0) {
        continue;
      }
      out.push({
        from: r.from,
        to: typeof r.to === 'string' ? r.to : '',
        regex: r.regex === true,
        enabled: r.enabled !== false
      });
    }
  } catch (e) {
    return parseReplaceRules('');
  }
  return out.length > 0 ? out : parseReplaceRules('');
}

export function cloneRule(r: ReplaceRule): ReplaceRule {
  return { from: r.from, to: r.to, regex: r.regex, enabled: r.enabled };
}

export function cloneRules(list: ReplaceRule[]): ReplaceRule[] {
  const out: ReplaceRule[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push(cloneRule(list[i]));
  }
  return out;
}

export function serializeReplaceRules(list: ReplaceRule[]): string {
  return JSON.stringify(list);
}

/** Runtime check used by the editor (empty patterns are invalid). */
export function isValidRegex(pattern: string): boolean {
  if (pattern.length === 0) {
    return false;
  }
  try {
    new RegExp(pattern);
    return true;
  } catch (e) {
    return false;
  }
}

/** Apply enabled rules in order; a bad rule is skipped, never aborts. */
export function applyReplaceRules(text: string, rules: ReplaceRule[]): string {
  let out: string = text;
  for (let i = 0; i < rules.length; i++) {
    const r = rules[i];
    if (!r.enabled || r.from.length === 0) {
      continue;
    }
    try {
      if (r.regex) {
        out = out.replace(new RegExp(r.from, 'g'), r.to);
      } else {
        out = out.split(r.from).join(r.to);
      }
    } catch (e) {
      /* one bad regex must not break the rest */
    }
  }
  return out;
}

function escapeQuoted(s: string): string {
  return s.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

/** Android TTS-RegEx.txt format: each line is  "from" "to"  (regex has '*'). */
export function exportRulesText(rules: ReplaceRule[]): string {
  const lines: string[] = [];
  for (let i = 0; i < rules.length; i++) {
    const r = rules[i];
    const from = (r.regex ? '*' : '') + r.from;
    lines.push('"' + escapeQuoted(from) + '" "' + escapeQuoted(r.to) + '"');
  }
  return lines.join('\n') + '\n';
}

function unescapeQuoted(s: string): string {
  let out = '';
  let esc = false;
  for (let i = 0; i < s.length; i++) {
    const c: string = s.charAt(i);
    if (esc) {
      out += c;
      esc = false;
    } else if (c === '\\') {
      esc = true;
    } else {
      out += c;
    }
  }
  return out;
}

export interface ImportRulesResult {
  rules: ReplaceRule[];
  skipped: number;
}

/** Parse TTS-RegEx.txt: quoted tokens, '*' prefix = regex, '#' prefix =
 *  kept-but-disabled (Android tombstone semantics). */
export function importRulesText(text: string): ImportRulesResult {
  const rules: ReplaceRule[] = [];
  let skipped = 0;
  const lines: string[] = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line: string = lines[i].replace(/\r/g, '').trim();
    if (line.length === 0 || line.startsWith('#')) {
      continue;
    }
    const tokens: string[] = [];
    let cur = '';
    let inQuote = false;
    let esc = false;
    for (let j = 0; j < line.length; j++) {
      const c: string = line.charAt(j);
      if (inQuote) {
        if (esc) {
          cur += '\\';
          cur += c;
          esc = false;
        } else if (c === '\\') {
          esc = true;
        } else if (c === '"') {
          tokens.push(cur);
          cur = '';
          inQuote = false;
        } else {
          cur += c;
        }
      } else if (c === '"') {
        inQuote = true;
      }
    }
    if (tokens.length < 2) {
      skipped++;
      continue;
    }
    let from: string = unescapeQuoted(tokens[0]);
    let enabled = true;
    let regex = false;
    if (from.startsWith('*')) {
      regex = true;
      from = from.substring(1);
    }
    if (from.startsWith('#')) {
      enabled = false;
      from = from.substring(1);
    }
    if (from.length === 0) {
      skipped++;
      continue;
    }
    if (regex && !isValidRegex(from)) {
      skipped++;
      continue;
    }
    rules.push({ from: from, to: unescapeQuoted(tokens[1]), regex: regex, enabled: enabled });
  }
  return { rules: rules, skipped: skipped };
}
