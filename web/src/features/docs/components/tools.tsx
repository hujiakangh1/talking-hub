/*
Copyright (C) 2023-2026 QuantumNous

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU Affero General Public License as
published by the Free Software Foundation, either version 3 of the
License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU Affero General Public License for more details.

You should have received a copy of the GNU Affero General Public License
along with this program. If not, see <https://www.gnu.org/licenses/>.

For commercial licensing, please contact support@quantumnous.com
*/
import { useTranslation } from 'react-i18next'

import { useDocsSite } from '../hooks/use-docs-site'
import { buildClaudeCodeSamples } from '../lib/code-samples'
import { CodeSampleTabs } from './code-samples'
import {
  DocsAddress,
  DocsExternalLink,
  DocsPage,
  DocsSection,
  DocsText,
  DocsUiLabel,
} from './docs-content'

export function Tools() {
  const { t } = useTranslation()
  const site = useDocsSite()

  return (
    <DocsPage
      title={t('Connect your tools')}
      intro={t(
        'Use {{name}} in any app that lets you set your own API address.',
        { name: site.name }
      )}
    >
      <DocsSection title={t('API address')}>
        <DocsText i18nKey='Most apps ask for an API address and a key. Enter this address, and a key from the <keys/> page.' />
        <DocsAddress value={site.baseUrl} />
        <DocsText i18nKey='Some apps add /v1 themselves. If requests fail with error 404, use this address instead.' />
        <DocsAddress value={site.rootUrl} />
      </DocsSection>

      <DocsSection title='Cherry Studio'>
        {site.hasCherryStudioImport && (
          <DocsText
            i18nKey='On the <keys/> page, open the menu next to a key and select <chat/>, then Cherry Studio. The address and the key are filled in for you.'
            components={{ chat: <DocsUiLabel>{t('Chat')}</DocsUiLabel> }}
          />
        )}
        <DocsText i18nKey='To set it up by hand, add a provider of the OpenAI type in the Cherry Studio settings. Enter your key and this address.' />
        <DocsAddress value={site.rootUrl} />
      </DocsSection>

      <DocsSection title='CC Switch'>
        <DocsText
          i18nKey='<ccswitch/> is a desktop app that switches Claude Code, Codex and Gemini CLI between API providers.'
          components={{
            ccswitch: (
              <DocsExternalLink href='https://ccswitch.io'>
                CC Switch
              </DocsExternalLink>
            ),
          }}
        />
        <DocsText i18nKey='After you install it, open the menu next to a key on the <keys/> page and select CC Switch.' />
        <DocsText
          i18nKey='Choose the app and its primary model, then select <open/>.'
          components={{
            open: <DocsUiLabel>{t('Open CC Switch')}</DocsUiLabel>,
          }}
        />
      </DocsSection>

      <DocsSection title='Claude Code'>
        <DocsText i18nKey='To use Claude Code without CC Switch, set these variables in the terminal before you start it.' />
        <CodeSampleTabs samples={buildClaudeCodeSamples(site.rootUrl)} />
        <DocsText i18nKey='Both models must support the Claude format. Claude Code uses the smaller one for background work.' />
      </DocsSection>
    </DocsPage>
  )
}
