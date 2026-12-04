import { i18n, resourceManager } from '@kit.LocalizationKit';

/**
 * 0.9.76 P2: application language options (Android AppState.langCodes subset).
 *
 * `code` is the value stored in ReaderSettings.appLang (BCP-47 for non-empty),
 * `qualifier` is the HarmonyOS resource directory ('' = base/English).
 * RTL languages are intentionally not included in this batch.
 */

export interface LangOption {
  /** stored value: '' = follow system, otherwise BCP-47 */
  code: string;
  /** language tag passed to i18n.System.setAppPreferredLanguage */
  bcp47: string;
  /** native display name */
  nativeName: string;
  /** resources/<qualifier>/element ('' = base) */
  qualifier: string;
}


/* P2: resourceManager.getStringSync always uses the *system* locale, so the
 * app-preferred language (i18n.System.setAppPreferredLanguage) only changed
 * the $r()-based parts of the UI. Resolve plain-string lookups through an
 * override resource manager bound to the app language instead. */
let overrideRm: resourceManager.ResourceManager | undefined = undefined;
let overrideLocale: string = '';

export function localizedString(rm: resourceManager.ResourceManager, r: Resource): string {
  try {
    const locale: string = i18n.System.getAppPreferredLanguage();
    if (locale.length === 0 || locale === 'default') {
      return rm.getStringSync(r);
    }
    if (overrideRm === undefined || overrideLocale !== locale) {
      const cfg: resourceManager.Configuration = rm.getConfigurationSync();
      cfg.locale = locale;
      overrideRm = rm.getOverrideResourceManager(cfg);
      overrideLocale = locale;
    }
    return overrideRm.getStringSync(r);
  } catch (e) {
    return rm.getStringSync(r);
  }
}

/* A3-P0: $r() names must be compile-time literals, so runtime-selected keys
 * (WebDAV error codes) resolve through the override resource manager here. */
export function localizedStringByName(rm: resourceManager.ResourceManager, name: string): string {
  try {
    const locale: string = i18n.System.getAppPreferredLanguage();
    if (locale.length === 0 || locale === 'default') {
      return rm.getStringByNameSync(name);
    }
    if (overrideRm === undefined || overrideLocale !== locale) {
      const cfg: resourceManager.Configuration = rm.getConfigurationSync();
      cfg.locale = locale;
      overrideRm = rm.getOverrideResourceManager(cfg);
      overrideLocale = locale;
    }
    return overrideRm.getStringByNameSync(name);
  } catch (e) {
    try {
      return rm.getStringByNameSync(name);
    } catch (e2) {
      return name;
    }
  }
}

export const LANGS: LangOption[] = [
  { code: '', bcp47: '', nativeName: '', qualifier: '' },
  { code: 'zh-Hans', bcp47: 'zh-Hans', nativeName: '简体中文', qualifier: 'zh_CN' },
  { code: 'zh-Hant', bcp47: 'zh-Hant', nativeName: '繁體中文', qualifier: 'zh_TW' },
  { code: 'en', bcp47: 'en-US', nativeName: 'English', qualifier: '' },
  { code: 'ja', bcp47: 'ja-JP', nativeName: '日本語', qualifier: 'ja_JP' },
  { code: 'ko', bcp47: 'ko-KR', nativeName: '한국어', qualifier: 'ko_KR' },
  { code: 'ru', bcp47: 'ru-RU', nativeName: 'Русский', qualifier: 'ru_RU' },
  { code: 'de', bcp47: 'de-DE', nativeName: 'Deutsch', qualifier: 'de_DE' },
  { code: 'fr', bcp47: 'fr-FR', nativeName: 'Français', qualifier: 'fr_FR' },
  { code: 'es', bcp47: 'es-ES', nativeName: 'Español', qualifier: 'es_ES' },
  { code: 'pt', bcp47: 'pt-PT', nativeName: 'Português', qualifier: 'pt' },
  { code: 'ar', bcp47: 'ar', nativeName: 'العربية', qualifier: 'ar' }
];

/** C4: RTL languages (layout mirroring + reader direction). */
export function isRtlLang(code: string): boolean {
  const c: string = migrateLangCode(code);
  return c === 'ar' || c === 'he' || c === 'fa' || c === 'ur';
}

/** Migrate legacy settings values ('zh'/'en') to the new BCP-47 codes. */
export function migrateLangCode(code: string): string {
  if (code === 'zh') {
    return 'zh-Hans';
  }
  if (code === 'en') {
    return 'en';
  }
  return code;
}

export function findLang(code: string): LangOption | undefined {
  const c: string = migrateLangCode(code);
  for (let i = 0; i < LANGS.length; i++) {
    if (LANGS[i].code === c) {
      return LANGS[i];
    }
  }
  return undefined;
}

/** BCP-47 tag for setAppPreferredLanguage ('' = follow system). */
export function bcp47Of(code: string): string {
  const l: LangOption | undefined = findLang(code);
  return l !== undefined ? l.bcp47 : '';
}

/** Native display name; '' means the row shows the localized "system" label. */
export function nativeNameOf(code: string): string {
  const l: LangOption | undefined = findLang(code);
  return l !== undefined ? l.nativeName : code;
}
