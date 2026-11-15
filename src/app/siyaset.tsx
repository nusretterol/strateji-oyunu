import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="siyaset" title="Siyaset" subtitle="Türkiye · Başkanlık cumhuriyeti">
      <Panel>
        <Text style={{ color: colors.muted }}>Parti, meclis ve kanunlar Faz 2'de eklenecek.</Text>
      </Panel>
    </Screen>
  );
}
