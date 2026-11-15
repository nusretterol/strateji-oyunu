import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="magaza" title="Mağaza" subtitle="Altın, premium ve teklifler">
      <Panel>
        <Text style={{ color: colors.muted }}>Mağaza ve ödeme doğrulaması Faz 1'de eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
