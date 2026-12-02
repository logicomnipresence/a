export const locales = ["en", "es", "fr", "it", "ja", "zh-hans"] as const;

export type Locale = (typeof locales)[number];

export interface LandingCopy {
  htmlLang: string;
  label: string;
  shortLabel: string;
  badge: string;
  metaDescription: string;
  scenes: readonly [
    { heading: string; body: string },
    { heading: string; body: string },
    { heading: string; body: string },
    { heading: string; body: string },
  ];
  ui: {
    language: string;
    appStoreLabel: string;
    appStoreAlt: string;
    signupNote: string;
    sceneNavigation: string;
    previousScene: string;
    nextScene: string;
    returnToCommunities: string;
    exploreNetwork: string;
    soundOn: string;
    soundOff: string;
    sceneStatus: string;
    movingStatus: string;
  };
}

export const landingCopy = {
  en: {
    htmlLang: "en",
    label: "English",
    shortLabel: "EN",
    badge: "/images/app-store/en.svg",
    metaDescription:
      "Create your identity without an email or phone number, shape your own feed, and message with end-to-end encryption.",
    scenes: [
      {
        heading: "a social media",
        body: "A place to be together without being owned.",
      },
      {
        heading: "Find your people.",
        body: "Follow your interests and shape your own feed—without a hidden algorithm deciding for you.",
      },
      {
        heading: "Come as you are. Leave with yourself.",
        body: "",
      },
      {
        heading: "One identity. Many communities.",
        body: "Your profile and connections move with you. Your direct messages are end-to-end encrypted.",
      },
    ],
    ui: {
      language: "Language",
      appStoreLabel: "Download a social media on the App Store",
      appStoreAlt: "Download on the App Store",
      signupNote: "No email or phone number required.",
      sceneNavigation: "Scene navigation",
      previousScene: "Go to previous section",
      nextScene: "Go to next section",
      returnToCommunities: "Return to communities",
      exploreNetwork: "Explore the open network",
      soundOn: "Turn sound on",
      soundOff: "Mute sound",
      sceneStatus: "Scene {current} of {total}",
      movingStatus: "Moving to scene {current}",
    },
  },
  es: {
    htmlLang: "es",
    label: "Español",
    shortLabel: "ES",
    badge: "/images/app-store/es.svg",
    metaDescription:
      "Crea tu identidad sin correo ni teléfono, controla tu propio feed y conversa con cifrado de extremo a extremo.",
    scenes: [
      {
        heading: "a social media",
        body: "Un lugar para estar juntos sin pertenecerle a ninguna plataforma.",
      },
      {
        heading: "Encuentra a tu gente.",
        body: "Sigue tus intereses y da forma a tu propio feed, sin que un algoritmo oculto decida por ti.",
      },
      {
        heading: "Ven tal como eres. Llévate lo que es tuyo.",
        body: "",
      },
      {
        heading: "Una identidad. Muchas comunidades.",
        body: "Tu perfil y tus conexiones van contigo. Tus mensajes directos están cifrados de extremo a extremo.",
      },
    ],
    ui: {
      language: "Idioma",
      appStoreLabel: "Descargar a social media en el App Store",
      appStoreAlt: "Descargar en el App Store",
      signupNote: "No requiere correo electrónico ni número de teléfono.",
      sceneNavigation: "Navegación entre escenas",
      previousScene: "Ir a la sección anterior",
      nextScene: "Ir a la sección siguiente",
      returnToCommunities: "Volver a las comunidades",
      exploreNetwork: "Explorar la red abierta",
      soundOn: "Activar sonido",
      soundOff: "Silenciar",
      sceneStatus: "Escena {current} de {total}",
      movingStatus: "Yendo a la escena {current}",
    },
  },
  fr: {
    htmlLang: "fr",
    label: "Français",
    shortLabel: "FR",
    badge: "/images/app-store/fr.svg",
    metaDescription:
      "Créez votre identité sans e-mail ni téléphone, façonnez votre propre fil et échangez avec un chiffrement de bout en bout.",
    scenes: [
      {
        heading: "a social media",
        body: "Un endroit où être ensemble, sans appartenir à aucune plateforme.",
      },
      {
        heading: "Trouvez les vôtres.",
        body: "Suivez vos centres d’intérêt et façonnez votre propre fil, sans qu’un algorithme opaque décide à votre place.",
      },
      {
        heading: "Venez comme vous êtes. Repartez avec ce qui vous appartient.",
        body: "",
      },
      {
        heading: "Une identité. Plusieurs communautés.",
        body: "Votre profil et vos relations vous suivent. Vos messages privés sont chiffrés de bout en bout.",
      },
    ],
    ui: {
      language: "Langue",
      appStoreLabel: "Télécharger a social media sur l’App Store",
      appStoreAlt: "Télécharger dans l’App Store",
      signupNote: "Aucune adresse e-mail ni aucun numéro de téléphone requis.",
      sceneNavigation: "Navigation entre les scènes",
      previousScene: "Aller à la section précédente",
      nextScene: "Aller à la section suivante",
      returnToCommunities: "Revenir aux communautés",
      exploreNetwork: "Explorer le réseau ouvert",
      soundOn: "Activer le son",
      soundOff: "Couper le son",
      sceneStatus: "Scène {current} sur {total}",
      movingStatus: "Passage à la scène {current}",
    },
  },
  it: {
    htmlLang: "it",
    label: "Italiano",
    shortLabel: "IT",
    badge: "/images/app-store/it.svg",
    metaDescription:
      "Crea la tua identità senza email o telefono, modella il tuo feed e conversa con crittografia end-to-end.",
    scenes: [
      {
        heading: "a social media",
        body: "Un posto per stare insieme senza appartenere a nessuna piattaforma.",
      },
      {
        heading: "Trova le persone giuste.",
        body: "Segui i tuoi interessi e crea il tuo feed, senza che un algoritmo nascosto decida per te.",
      },
      {
        heading: "Vieni come sei. Porta con te ciò che è tuo.",
        body: "",
      },
      {
        heading: "Un’identità. Tante comunità.",
        body: "Il tuo profilo e le tue connessioni si muovono con te. I tuoi messaggi diretti sono crittografati end-to-end.",
      },
    ],
    ui: {
      language: "Lingua",
      appStoreLabel: "Scarica a social media sull’App Store",
      appStoreAlt: "Scarica sull’App Store",
      signupNote: "Non servono email né numero di telefono.",
      sceneNavigation: "Navigazione tra le scene",
      previousScene: "Vai alla sezione precedente",
      nextScene: "Vai alla sezione successiva",
      returnToCommunities: "Torna alle comunità",
      exploreNetwork: "Esplora la rete aperta",
      soundOn: "Attiva l’audio",
      soundOff: "Disattiva l’audio",
      sceneStatus: "Scena {current} di {total}",
      movingStatus: "Passaggio alla scena {current}",
    },
  },
  ja: {
    htmlLang: "ja",
    label: "日本語",
    shortLabel: "JA",
    badge: "/images/app-store/ja.svg",
    metaDescription:
      "メールアドレスも電話番号も使わずに自分のアイデンティティをつくり、フィードを自分で選び、エンドツーエンド暗号化で会話できます。",
    scenes: [
      {
        heading: "a social media",
        body: "誰のものにもならず、つながれる場所。",
      },
      {
        heading: "仲間を見つけよう。",
        body: "興味のあるものをフォローし、自分のフィードを自分でつくる。見えないアルゴリズムに任せない。",
      },
      {
        heading: "ありのままで来て、自分のままで帰ろう。",
        body: "",
      },
      {
        heading: "ひとつの自分。\nいくつもの居場所。",
        body: "プロフィールもつながりも、そのまま持ち運べます。ダイレクトメッセージはエンドツーエンドで暗号化されます。",
      },
    ],
    ui: {
      language: "言語",
      appStoreLabel: "App Storeでa social mediaをダウンロード",
      appStoreAlt: "App Storeからダウンロード",
      signupNote: "メールアドレスも電話番号も必要ありません。",
      sceneNavigation: "シーンナビゲーション",
      previousScene: "前のセクションへ",
      nextScene: "次のセクションへ",
      returnToCommunities: "コミュニティに戻る",
      exploreNetwork: "オープンネットワークを探索",
      soundOn: "サウンドをオン",
      soundOff: "ミュート",
      sceneStatus: "{total}シーン中{current}シーン",
      movingStatus: "シーン{current}へ移動中",
    },
  },
  "zh-hans": {
    htmlLang: "zh-Hans",
    label: "简体中文",
    shortLabel: "中",
    badge: "/images/app-store/zh-hans.svg",
    metaDescription:
      "无需电子邮箱或手机号码即可创建身份，自主塑造信息流，并通过端到端加密进行交流。",
    scenes: [
      {
        heading: "a social media",
        body: "一个相聚，却不属于任何平台的地方。",
      },
      {
        heading: "找到同路的人。",
        body: "关注你的兴趣，塑造自己的信息流——不让隐形算法替你做决定。",
      },
      {
        heading: "自在而来，带着属于自己的一切离开。",
        body: "",
      },
      {
        heading: "一个身份，\n多个社区。",
        body: "你的个人资料和社交关系始终随你而行。私信采用端到端加密。",
      },
    ],
    ui: {
      language: "语言",
      appStoreLabel: "在App Store下载a social media",
      appStoreAlt: "从App Store下载",
      signupNote: "无需电子邮箱或手机号码。",
      sceneNavigation: "场景导航",
      previousScene: "前往上一部分",
      nextScene: "前往下一部分",
      returnToCommunities: "返回社区",
      exploreNetwork: "探索开放网络",
      soundOn: "打开声音",
      soundOff: "静音",
      sceneStatus: "第{current}个场景，共{total}个",
      movingStatus: "正在前往第{current}个场景",
    },
  },
} satisfies Record<Locale, LandingCopy>;

export const defaultLocale: Locale = "en";

export const localePath = (locale: Locale) =>
  locale === defaultLocale ? "/" : `/${locale}`;

export const isLocale = (value: string): value is Locale =>
  locales.includes(value as Locale);
