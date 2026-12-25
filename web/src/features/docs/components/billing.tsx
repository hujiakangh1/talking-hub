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
import { DocsPage, DocsSection, DocsText, DocsUiLabel } from './docs-content'

export function Billing() {
  const { t } = useTranslation()
  const site = useDocsSite()

  return (
    <DocsPage
      title={t('Billing and usage')}
      intro={t('How requests are charged, and where to see what you spent.')}
    >
      <DocsSection title={t('What a request costs')}>
        <DocsText i18nKey='Most models charge per token, with separate prices for input and output. Some, such as image models, charge per request.' />
        {site.hasModelSquare && (
          <DocsText i18nKey='The price of each model is on the <square/> page.' />
        )}
      </DocsSection>

      <DocsSection title={t('When you are charged')}>
        <DocsText i18nKey='When a request starts, its estimated cost may be held from your balance. When it finishes, you pay for what it used and get the rest back.' />
        <DocsText i18nKey='If a request fails, the held amount is returned.' />
      </DocsSection>

      <DocsSection title={t('See what you spent')}>
        <DocsText i18nKey='The <logs/> page lists each request with its model, usage and cost.' />
      </DocsSection>

      <DocsSection title={t('Limit what a key can spend')}>
        <DocsText
          i18nKey='When you create or edit a key, turn off <unlimited/> and enter a quota. The key stops working when the quota runs out.'
          components={{
            unlimited: <DocsUiLabel>{t('Unlimited Quota')}</DocsUiLabel>,
          }}
        />
        <DocsText i18nKey='You can also give a key an expiration date, and limit the models and IP addresses it works with.' />
      </DocsSection>

      <DocsSection title={t('Top up')}>
        <DocsText i18nKey='Add funds on the <wallet/> page. When your balance runs out, requests are refused until you top up.' />
      </DocsSection>
    </DocsPage>
  )
}
