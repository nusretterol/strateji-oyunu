import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="harita" title="Harita" subtitle="Marmara sektörü">
      <Panel>
        <Text style={{ color: colors.muted }}>Harita MapLibre ile Faz 1'de eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
