import { Text } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel } from '@/components/ui';
import { t } from '@/i18n';
import { colors } from '@/theme';

export default function Page() {
  return (
    <Screen section="magaza" title={t('Mağaza')} subtitle={t('Altın, premium ve teklifler')}>
      <Panel>
        <Text style={{ color: colors.muted }}>{t('Mağaza yakında açılacak.')}</Text>
      </Panel>
    </Screen>
  );
}
