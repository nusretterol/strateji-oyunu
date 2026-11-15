// Oyunun renk ve ölçü sistemi. Tasarım tuvalindeki "canlı" temayla aynı değerler.
export const colors = {
  bg: '#110E24', // menü ve dış zemin
  stage: '#1C1838', // içerik alanı
  panel: '#26214A',
  panelAlt: '#2F2A58',
  line: '#3A3470',
  text: '#F4F2FF',
  muted: '#ABA6D6',
  faint: '#9D97C9',
  friend: '#2EE6A6', // dost taraf, ana aksiyon
  friendDark: '#13A174',
  enemy: '#FF5A6E', // rakip, uyarı
  enemyDark: '#B8263A',
  gold: '#FFC83D', // altın ve ödüller
  goldDark: '#C28E00',
  goldBg: '#3D3216',
  xp: '#A98BFF',
  xpDark: '#6E4FD8',
  money: '#4DB8FF',
  shop: '#FF8FD0',
} as const;

// Her bölümün kendi rengi: seçili menü öğesi ve içerik alanının kenarı bu rengi alır.
export const sections = {
  index: { label: 'ANA ÜS', color: colors.friend },
  harita: { label: 'HARİTA', color: colors.money },
  statlar: { label: 'STATLAR', color: colors.xp },
  savas: { label: 'SAVAŞ', color: colors.enemy },
  siyaset: { label: 'SİYASET', color: colors.gold },
  pazar: { label: 'EKONOMİ', color: colors.shop },
} as const;

export type SectionKey = keyof typeof sections;

export const radius = { sm: 10, md: 14, lg: 16, pill: 999 } as const;
export const space = { xs: 4, sm: 8, md: 10, lg: 12, xl: 16 } as const;

// Dokunma hedefleri en az 44 px olmalı.
export const touch = 44;
