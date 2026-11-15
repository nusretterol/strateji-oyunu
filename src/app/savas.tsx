import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="savas" title="Savaş" subtitle="2 aktif cephe">
      <Panel>
        <Text style={{ color: colors.muted }}>Savaş ekranı Faz 3'te eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
