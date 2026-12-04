/**
 * 0.9.75 P1: configurable in-app web dictionaries / search engines
 * (Android app-WebDict.json + app-WebSearch.json parity).
 *
 * URL template rules (same as Android AppData.getDictionaries):
 *   1 x %s -> the selected text
 *   2 x %s -> from language, text
 *   3 x %s -> from language, to language, text
 * Names of disabled entries stay in the list but disappear from the
 * selection menu.
 */

export interface DictProvider {
  /** stable id (built-ins use fixed values; user entries are timestamped) */
  id: string;
  /** 'dict' (dictionary) | 'search' (web search engine) */
  kind: string;
  /** display name */
  name: string;
  /** URL template containing 1..3 %s placeholders */
  url: string;
  /** false = hidden from the selection menu */
  enabled: boolean;
  /** built-in entry (edited like any other, but shown as a preset) */
  builtin?: boolean;
}

export const DICT_KIND_DICT: string = 'dict';
export const DICT_KIND_SEARCH: string = 'search';

/** Language choices for the from/to pickers (Android fromLang/toLang). */
export const DICT_LANGS: string[] = ['auto', 'en', 'zh-CN', 'zh-TW', 'ja', 'ko',
  'fr', 'de', 'es', 'ru', 'it', 'pt', 'ar', 'hi'];

export function dictLangLabel(code: string): string {
  if (code === 'auto') {
    return '自动检测';
  }
  if (code === 'zh-CN') {
    return '中文(简体)';
  }
  if (code === 'zh-TW') {
    return '中文(繁体)';
  }
  if (code === 'en') {
    return 'English';
  }
  if (code === 'ja') {
    return '日本語';
  }
  if (code === 'ko') {
    return '한국어';
  }
  if (code === 'fr') {
    return 'Français';
  }
  if (code === 'de') {
    return 'Deutsch';
  }
  if (code === 'es') {
    return 'Español';
  }
  if (code === 'ru') {
    return 'Русский';
  }
  if (code === 'it') {
    return 'Italiano';
  }
  if (code === 'pt') {
    return 'Português';
  }
  if (code === 'ar') {
    return 'العربية';
  }
  if (code === 'hi') {
    return 'हिन्दी';
  }
  return code;
}

/** Built-in defaults: 有道 / Google 翻译 / 必应词典 + Google / 必应搜索. */
export const DEFAULT_DICT_PROVIDERS: DictProvider[] = [
  {
    id: 'youdao', kind: 'dict', name: '有道词典',
    url: 'https://dict.youdao.com/result?word=%s&lang=en',
    enabled: true, builtin: true
  },
  {
    id: 'google-translate', kind: 'dict', name: 'Google 翻译',
    url: 'https://translate.google.com/?sl=%s&tl=%s&text=%s&op=translate',
    enabled: true, builtin: true
  },
  {
    id: 'bing-dict', kind: 'dict', name: '必应词典',
    url: 'https://cn.bing.com/dict/search?q=%s',
    enabled: true, builtin: true
  },
  {
    id: 'google-search', kind: 'search', name: 'Google',
    url: 'https://www.google.com/search?q=%s',
    enabled: true, builtin: true
  },
  {
    id: 'bing-search', kind: 'search', name: '必应',
    url: 'https://www.bing.com/search?q=%s',
    enabled: true, builtin: true
  },
  /* B6: Android app-WebDict.json (25) + app-WebSearch.json (4) templates;
   * names starting with '_' are imported disabled and can be deleted. */
  {
    id: 'android-dict-dictionary-com', kind: 'dict', name: "Dictionary.com",
    url: "http://dictionary.reference.com/browse/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-oxford', kind: 'dict', name: "Oxford",
    url: "https://www.oxfordlearnersdictionaries.com/definition/english/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-longman', kind: 'dict', name: "Longman",
    url: "http://www.ldoceonline.com/search/?q=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-cambridge', kind: 'dict', name: "Cambridge",
    url: "http://dictionary.cambridge.org/dictionary/american-english/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-macmillan', kind: 'dict', name: "Macmillan",
    url: "http://www.macmillandictionary.com/dictionary/british/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-collins', kind: 'dict', name: "Collins",
    url: "http://www.collinsdictionary.com/dictionary/english/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-merriam-webster', kind: 'dict', name: "Merriam-Webster",
    url: "http://www.merriam-webster.com/dictionary/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-1tudien', kind: 'dict', name: "1tudien",
    url: "http://www.1tudien.com/?w=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-vdict', kind: 'dict', name: "Vdict",
    url: "http://vdict.com/%s,1,0,0.html",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-wikipedia', kind: 'dict', name: "Wikipedia",
    url: "https://%s.m.wikipedia.org/wiki/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-wiktionary', kind: 'dict', name: "Wiktionary",
    url: "https://%s.m.wiktionary.org/wiki/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-academic-ru', kind: 'dict', name: "Academic.ru",
    url: "https://dic.academic.ru/searchall.php?SWord=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-treccani-it', kind: 'dict', name: "Treccani.it",
    url: "https://www.treccani.it/vocabolario/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-deepl-com', kind: 'dict', name: "Deepl.com",
    url: "https://www.deepl.com/translator#%s/%s/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-vocabulary-com', kind: 'dict', name: "Vocabulary.com",
    url: "https://www.vocabulary.com/dictionary/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-ukrlit-org', kind: 'dict', name: "Ukrlit.org",
    url: "http://ukrlit.org/slovnyk/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-slovnyk-ua', kind: 'dict', name: "Slovnyk.ua",
    url: "https://slovnyk.ua/index.php?swrd=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-lingvo-ru', kind: 'dict', name: "Lingvo.ru",
    url: "http://www.lingvo-online.ru/en/Translate/%s-%s/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-wiktionary-org', kind: 'dict', name: "Wiktionary.org",
    url: "https://%s.wiktionary.org/wiki/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-perseus-greek', kind: 'dict', name: "Perseus Greek",
    url: "http://www.perseus.tufts.edu/hopper/morph?l=%s&la=greek",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-s-ownik-wsjp-pl', kind: 'dict', name: "Słownik wsjp.pl",
    url: "https://wsjp.pl/szukaj/podstawowe/wyniki?szukaj=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-rae-es', kind: 'dict', name: "rae.es",
    url: "https://dle.rae.es/?w=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-dict-thefreedictionary', kind: 'dict', name: "TheFreeDictionary",
    url: "https://www.thefreedictionary.com/%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-search-disabled-dict-starts-with', kind: 'search', name: "Disabled dict starts with _",
    url: "https://translate.google.com/#%s/%s/%s",
    enabled: false, builtin: true
  },
  {
    id: 'android-search-google', kind: 'search', name: "Google",
    url: "http://www.google.com/search?q=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-search-startpage', kind: 'search', name: "StartPage",
    url: "https://www.startpage.com/sp/search?query=%s",
    enabled: true, builtin: true
  },
  {
    id: 'android-search-duckduckgo', kind: 'search', name: "DuckDuckGo",
    url: "https://duckduckgo.com/?q=%s",
    enabled: true, builtin: true
  }
];

export function defaultDictProvidersJson(): string {
  return serializeDictProviders(DEFAULT_DICT_PROVIDERS);
}

function cloneProvider(p: DictProvider): DictProvider {
  const out: DictProvider = {
    id: p.id, kind: p.kind, name: p.name, url: p.url, enabled: p.enabled
  };
  if (p.builtin === true) {
    out.builtin = true;
  }
  return out;
}

function defaultProviders(): DictProvider[] {
  const out: DictProvider[] = [];
  for (let i = 0; i < DEFAULT_DICT_PROVIDERS.length; i++) {
    out.push(cloneProvider(DEFAULT_DICT_PROVIDERS[i]));
  }
  return out;
}

/** Parse the settings JSON; invalid/empty input falls back to the defaults. */
export function parseDictProviders(json: string): DictProvider[] {
  if (typeof json !== 'string' || json.length === 0) {
    return defaultProviders();
  }
  try {
    const raw: DictProvider[] = JSON.parse(json) as DictProvider[];
    if (!Array.isArray(raw)) {
      return defaultProviders();
    }
    const out: DictProvider[] = [];
    for (let i = 0; i < raw.length; i++) {
      const r: DictProvider = raw[i];
      if (r === undefined) {
        continue;
      }
      if (typeof r.name !== 'string' || r.name.length === 0) {
        continue;
      }
      if (typeof r.url !== 'string' || r.url.length === 0) {
        continue;
      }
      const kind: string = r.kind === DICT_KIND_SEARCH ? DICT_KIND_SEARCH : DICT_KIND_DICT;
      const id: string = typeof r.id === 'string' && r.id.length > 0
        ? r.id : ('p' + i + '-' + Date.now());
      const p: DictProvider = {
        id: id, kind: kind, name: r.name, url: r.url, enabled: r.enabled !== false
      };
      if (r.builtin === true) {
        p.builtin = true;
      }
      out.push(p);
    }
    return out.length > 0 ? out : defaultProviders();
  } catch (e) {
    return defaultProviders();
  }
}

/** Serialize for ReaderSettings.dictProviders (JSON-in-string, like tabsOrder). */
export function serializeDictProviders(list: DictProvider[]): string {
  const out: object[] = [];
  for (let i = 0; i < list.length; i++) {
    const p: DictProvider = list[i];
    const o: Record<string, Object> = {
      'id': p.id, 'kind': p.kind, 'name': p.name, 'url': p.url, 'enabled': p.enabled
    };
    if (p.builtin === true) {
      o['builtin'] = true;
    }
    out.push(o);
  }
  return JSON.stringify(out);
}

/** Count the %s placeholders in a template. */
export function dictTemplateCount(tpl: string): number {
  let count: number = 0;
  let idx: number = 0;
  while (true) {
    const at: number = tpl.indexOf('%s', idx);
    if (at < 0) {
      break;
    }
    count++;
    idx = at + 2;
  }
  return count;
}

/** Valid save target: http(s) + 1..3 placeholders (Android template rules). */
export function validateDictUrl(tpl: string): boolean {
  if (typeof tpl !== 'string') {
    return false;
  }
  const u: string = tpl.trim();
  if (!u.startsWith('http://') && !u.startsWith('https://')) {
    return false;
  }
  const n: number = dictTemplateCount(u);
  return n >= 1 && n <= 3;
}

/** Fill the template: 1=%s text, 2=from+text, 3=from+to+text (Android). */
export function formatDictUrl(tpl: string, text: string, from: string, to: string): string {
  const t: string = encodeURIComponent(text);
  const parts: string[] = tpl.split('%s');
  if (parts.length === 2) {
    return parts[0] + t + parts[1];
  }
  if (parts.length === 3) {
    return parts[0] + encodeURIComponent(from) + parts[1] + t + parts[2];
  }
  if (parts.length === 4) {
    return parts[0] + encodeURIComponent(from) + parts[1] + encodeURIComponent(to)
      + parts[2] + t + parts[3];
  }
  return tpl.replace('%s', t);
}

export function newDictId(): string {
  return 'u' + Date.now() + '-' + Math.floor(Math.random() * 1000);
}

export function findDictProvider(list: DictProvider[], id: string): DictProvider | undefined {
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === id) {
      return list[i];
    }
  }
  return undefined;
}

/** First enabled dictionary (default-id repair after edits/deletes). */
export function firstEnabledDict(list: DictProvider[]): DictProvider | undefined {
  for (let i = 0; i < list.length; i++) {
    if (list[i].kind === DICT_KIND_DICT && list[i].enabled) {
      return list[i];
    }
  }
  return undefined;
}
