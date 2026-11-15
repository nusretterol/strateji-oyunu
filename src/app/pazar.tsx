import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="pazar" title="Pazar" subtitle="Kaynak ve silah alım satımı">
      <Panel>
        <Text style={{ color: colors.muted }}>Pazar Faz 1'de eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
