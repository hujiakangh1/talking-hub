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
import { Link } from '@tanstack/react-router'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'

import { buttonVariants } from '@/components/ui/button'
import { cn } from '@/lib/utils'

import { useDocsSite } from '../hooks/use-docs-site'
import { buildOpenAISamples } from '../lib/code-samples'
import { CodeSampleTabs } from './code-samples'
import { DocsPage, DocsText, DocsUiLabel } from './docs-content'

function Step(props: { number: number; title: string; children: ReactNode }) {
  return (
    <li className='flex gap-4 md:gap-5'>
      <span
        aria-hidden='true'
        className='bg-muted flex size-8 shrink-0 items-center justify-center rounded-full text-sm font-semibold tabular-nums'
      >
        {props.number}
      </span>
      <div className='min-w-0 flex-1 space-y-4 pt-0.5'>
        <h2 className='text-xl leading-7 font-semibold'>{props.title}</h2>
        {props.children}
      </div>
    </li>
  )
}

export function QuickStart() {
  const { t } = useTranslation()
  const site = useDocsSite()

  return (
    <DocsPage
      title={t('Quick start')}
      intro={t('Create an API key for {{name}} and send your first request.', {
        name: site.name,
      })}
    >
      <ol className='mt-10 space-y-10'>
        <Step number={1} title={t('Create an account')}>
          <DocsText
            i18nKey={
              site.registrationOpen
                ? 'If you already have an account, sign in instead.'
                : 'Registration is closed at the moment. If you already have an account, sign in.'
            }
          />
          <div className='flex flex-wrap gap-3'>
            {site.registrationOpen && (
              <Link to='/sign-up' className={buttonVariants()}>
                {t('Sign up')}
              </Link>
            )}
            <Link
              to='/sign-in'
              className={cn(buttonVariants({ variant: 'outline' }))}
            >
              {t('Sign in')}
            </Link>
          </div>
        </Step>

        <Step number={2} title={t('Add funds to your balance')}>
          <DocsText i18nKey='Top up on the <wallet/> page. If your account already has a balance, skip this step.' />
        </Step>

        <Step number={3} title={t('Create a key')}>
          <DocsText
            i18nKey='On the <keys/> page, select <create/>. Then open the menu next to the new key and select <copy/>.'
            components={{
              create: <DocsUiLabel>{t('Create API Key')}</DocsUiLabel>,
              copy: <DocsUiLabel>{t('Copy Key')}</DocsUiLabel>,
            }}
          />
          <DocsText i18nKey='Keep the key private. Anyone who has it can spend your balance.' />
        </Step>

        <Step number={4} title={t('Send a request')}>
          <DocsText
            i18nKey={
              site.hasModelSquare
                ? 'Replace YOUR_API_KEY with your key, and your-model with a model name from the <square/> page.'
                : 'Replace YOUR_API_KEY with your key, and your-model with a model name.'
            }
          />
          <CodeSampleTabs samples={buildOpenAISamples(site.baseUrl)} />
          <DocsText i18nKey='The request and its cost then appear on the <logs/> page.' />
        </Step>
      </ol>
    </DocsPage>
  )
}
