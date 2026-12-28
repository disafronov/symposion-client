interface TelegramWebAppLike {
  initData?: string;
  ready?: () => void;
  expand?: () => void;
}

interface TelegramNamespaceLike {
  WebApp?: TelegramWebAppLike;
}

interface SymposionClientConfig {
  serverUrl?: string;
  publicUrl?: string;
  wireVersion?: string | number;
  telegramAuthPath?: string;
}

interface Window {
  __SYMPOSION_CONFIG__?: SymposionClientConfig;
  Telegram?: TelegramNamespaceLike;
}
