import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="perkler" title="Perkler" subtitle="Okul endeksi 9">
      <Panel>
        <Text style={{ color: colors.muted }}>Perk listesi ve eğitim zamanlayıcısı Faz 1'de eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
