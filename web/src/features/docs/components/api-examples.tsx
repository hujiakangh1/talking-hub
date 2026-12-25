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
import {
  buildClaudeSamples,
  buildGeminiSamples,
  buildListModelsSample,
  buildOpenAISamples,
} from '../lib/code-samples'
import { CodeSampleBlock, CodeSampleTabs } from './code-samples'
import { DocsPage, DocsSection, DocsText } from './docs-content'

export function ApiExamples() {
  const { t } = useTranslation()
  const site = useDocsSite()
  const otherEndpoints = [
    { path: '/v1/responses', purpose: t('OpenAI Responses format') },
    { path: '/v1/embeddings', purpose: t('Turn text into vectors') },
    { path: '/v1/images/generations', purpose: t('Generate images') },
    { path: '/v1/audio/speech', purpose: t('Turn text into speech') },
    { path: '/v1/audio/transcriptions', purpose: t('Turn speech into text') },
  ]

  return (
    <DocsPage
      title={t('API examples')}
      intro={t('Call models in the OpenAI, Claude or Gemini format.')}
    >
      {site.hasModelSquare && (
        <div className='mt-4'>
          <DocsText i18nKey='The <square/> page shows which formats each model supports.' />
        </div>
      )}

      <DocsSection title={t('OpenAI format')}>
        <DocsText i18nKey='Works with the official OpenAI SDKs.' />
        <CodeSampleTabs samples={buildOpenAISamples(site.baseUrl)} />
      </DocsSection>

      <DocsSection title={t('Claude format')}>
        <DocsText i18nKey='Works with the official Anthropic SDKs. Their base URL has no /v1.' />
        <CodeSampleTabs samples={buildClaudeSamples(site.rootUrl)} />
      </DocsSection>

      <DocsSection title={t('Gemini format')}>
        <DocsText i18nKey='Works with the official Google Gen AI SDKs. Their base URL has no /v1.' />
        <CodeSampleTabs samples={buildGeminiSamples(site.rootUrl)} />
      </DocsSection>

      <DocsSection title={t('Streaming')}>
        <DocsText
          i18nKey='To receive the reply while it is being written, add <param/> to a request in the OpenAI or Claude format.'
          components={{
            param: (
              <code className='text-foreground font-mono text-sm'>
                "stream": true
              </code>
            ),
          }}
        />
        <DocsText
          i18nKey='In the Gemini format, replace <plain/> in the address with <stream/>.'
          components={{
            plain: (
              <code className='text-foreground font-mono text-sm'>
                generateContent
              </code>
            ),
            stream: (
              <code className='text-foreground font-mono text-sm wrap-anywhere'>
                streamGenerateContent?alt=sse
              </code>
            ),
          }}
        />
      </DocsSection>

      <DocsSection title={t('List models')}>
        <DocsText i18nKey='This request returns the models your key can use.' />
        <CodeSampleBlock sample={buildListModelsSample(site.baseUrl)} />
      </DocsSection>

      <DocsSection title={t('Other endpoints')}>
        <DocsText i18nKey='These use the same request format as the OpenAI API. Whether one works depends on the model.' />
        <dl className='divide-border border-border divide-y border-t'>
          {otherEndpoints.map((endpoint) => (
            <div
              key={endpoint.path}
              className='flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1 py-3'
            >
              <dt>
                <code className='font-mono text-sm wrap-anywhere'>
                  POST {endpoint.path}
                </code>
              </dt>
              <dd className='text-muted-foreground text-sm leading-6'>
                {endpoint.purpose}
              </dd>
            </div>
          ))}
        </dl>
      </DocsSection>
    </DocsPage>
  )
}
