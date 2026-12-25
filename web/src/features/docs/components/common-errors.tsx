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
import type { ReactElement } from 'react'
import { useTranslation } from 'react-i18next'

import { useDocsSite } from '../hooks/use-docs-site'
import { CodeSampleBlock } from './code-samples'
import { DocsPage, DocsSection, DocsText, DocsUiLabel } from './docs-content'

const ERROR_EXAMPLE = {
  label: 'JSON',
  language: 'json',
  code: `{
  "error": {
    "code": "insufficient_user_quota",
    "message": "Insufficient user quota ... (request id: 2026...)"
  }
}`,
}

type ErrorEntry = {
  status: string
  /** `error.code` or a fixed part of the message, as the API returns it. */
  code?: string
  causeKey: string
  fixKey: string
  components?: Record<string, ReactElement>
}

export function CommonErrors() {
  const { t } = useTranslation()
  const site = useDocsSite()
  const address = (value: string) => (
    <code className='text-foreground font-mono text-sm wrap-anywhere'>
      {value}
    </code>
  )

  const entries: ErrorEntry[] = [
    {
      status: '401',
      code: 'Invalid token',
      causeKey:
        'The key is wrong, disabled or expired, or its quota has run out.',
      fixKey:
        'Copy the whole key again, including sk-, and check its status on the <keys/> page.',
    },
    {
      status: '403',
      code: 'insufficient_user_quota',
      causeKey: 'Your balance is too low for this request.',
      fixKey: 'Top up on the <wallet/> page.',
    },
    {
      status: '403',
      code: 'pre_consume_token_quota_failed',
      causeKey: 'The remaining quota of the key is too low for this request.',
      fixKey: 'Edit the key and raise its quota, or turn on <unlimited/>.',
      components: {
        unlimited: <DocsUiLabel>{t('Unlimited Quota')}</DocsUiLabel>,
      },
    },
    {
      status: '403',
      code: 'no access to model',
      causeKey: 'The key is limited to certain models, and this is not one.',
      fixKey: 'Edit the key and change <limits/>.',
      components: { limits: <DocsUiLabel>{t('Model Limits')}</DocsUiLabel> },
    },
    {
      status: '403',
      code: 'access_denied',
      causeKey: 'The key only works from certain IP addresses.',
      fixKey: 'Edit the key and add your IP address to its whitelist.',
    },
    {
      status: '404',
      code: 'model_not_found',
      causeKey:
        'The model name is misspelled, or your account cannot use this model.',
      fixKey: site.hasModelSquare
        ? 'Copy the model name from the <square/> page.'
        : 'Check the spelling of the model name.',
    },
    {
      status: '404',
      code: 'Invalid URL',
      causeKey: 'The API address is wrong. Often /v1 appears in it twice.',
      fixKey: 'Remove /v1 from the address you entered: <root/>',
      components: { root: address(site.rootUrl) },
    },
    {
      status: '429',
      causeKey: 'Too many requests in a short time.',
      fixKey: 'Wait a minute, then send requests more slowly.',
    },
    {
      status: '500, 502, 503, 504',
      causeKey: 'The service or the model provider has a temporary problem.',
      fixKey: 'Try again in a few minutes, or use another model.',
    },
    {
      status: t('A web page instead of JSON'),
      causeKey: 'The API address is missing /v1.',
      fixKey: 'Add /v1 to the address you entered: <base/>',
      components: { base: address(site.baseUrl) },
    },
  ]

  return (
    <DocsPage
      title={t('Common errors')}
      intro={t('Find the status code or the text of the error you got.')}
    >
      <ul className='divide-border border-border mt-8 divide-y border-t'>
        {entries.map((entry) => (
          <li
            key={`${entry.status}:${entry.code ?? ''}`}
            className='space-y-2 py-6'
          >
            <h2 className='flex flex-wrap items-baseline gap-x-3 gap-y-1'>
              <span className='text-lg font-semibold tabular-nums'>
                {entry.status}
              </span>
              {entry.code && (
                <code className='text-muted-foreground font-mono text-sm wrap-anywhere'>
                  {entry.code}
                </code>
              )}
            </h2>
            <p className='leading-7'>{t(entry.causeKey)}</p>
            <DocsText i18nKey={entry.fixKey} components={entry.components} />
          </li>
        ))}
      </ul>

      <DocsSection title={t('If the problem remains')}>
        <DocsText i18nKey='Most error messages end with a request ID. Send it to us with your question, so that we can find the request.' />
        {site.contactEmail && (
          <a
            href={`mailto:${site.contactEmail}`}
            className='font-medium break-all underline underline-offset-4 hover:no-underline'
          >
            {site.contactEmail}
          </a>
        )}
        <CodeSampleBlock sample={ERROR_EXAMPLE} />
      </DocsSection>
    </DocsPage>
  )
}
