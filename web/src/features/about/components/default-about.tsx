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
import { useTranslation } from 'react-i18next'

import { CopyButton } from '@/components/copy-button'
import { buttonVariants } from '@/components/ui/button'
import { useStatus } from '@/hooks/use-status'
import { useSystemConfig } from '@/hooks/use-system-config'
import { getApiBaseUrl } from '@/lib/api-base-url'
import { resolveDocsLink } from '@/lib/docs-link'
import { parseHeaderNavModulesFromStatus } from '@/lib/nav-modules'
import { ROLE } from '@/lib/roles'
import { cn } from '@/lib/utils'
import { useAuthStore } from '@/stores/auth-store'

import { AboutSection } from './about-section'
import { ModelProviders } from './model-providers'
import { OpenSourceNotice } from './open-source-notice'

function toText(value: unknown): string {
  return typeof value === 'string' ? value.trim() : ''
}

/** Shown while the administrator has not written their own About content. */
export function DefaultAbout() {
  const { t } = useTranslation()
  const { systemName, logo } = useSystemConfig()
  const { status } = useStatus()
  const user = useAuthStore((state) => state.auth.user)

  const statusData = status as Record<string, unknown> | null
  const modules = parseHeaderNavModulesFromStatus(statusData)
  const canReadPricing =
    statusData !== null &&
    modules.pricing.enabled &&
    (!modules.pricing.requireAuth || user !== null)
  const docs = resolveDocsLink(statusData?.docs_link)
  const docsButtonClass = cn(
    buttonVariants({ variant: 'outline' }),
    'h-10 px-4'
  )
  const companyName = toText(statusData?.company_name)
  const contactEmail = toText(statusData?.contact_email)
  const baseUrl = getApiBaseUrl(
    statusData?.server_address,
    window.location.origin
  )

  return (
    <div className='mx-auto max-w-4xl pt-8 pb-12 md:pt-16'>
      <header className='pb-12 md:pb-16'>
        <img src={logo} alt='' className='size-14 rounded-xl object-contain' />
        <h1 className='mt-6 text-3xl leading-tight font-semibold tracking-tight text-balance break-words md:text-5xl'>
          {t('About {{name}}', { name: systemName })}
        </h1>
        <p className='text-muted-foreground mt-4 max-w-xl text-lg leading-8 text-pretty'>
          {t('One API key for the leading AI models.')}
        </p>
        <div className='mt-7 flex flex-wrap gap-3 empty:hidden'>
          {modules.pricing.enabled && (
            <Link to='/pricing' className={cn(buttonVariants(), 'h-10 px-4')}>
              {t('Browse models')}
            </Link>
          )}
          {modules.docs && docs.external && (
            <a
              href={docs.href}
              target='_blank'
              rel='noopener noreferrer'
              className={docsButtonClass}
            >
              {t('Read the docs')}
            </a>
          )}
          {modules.docs && !docs.external && (
            <Link to={docs.href} className={docsButtonClass}>
              {t('Read the docs')}
            </Link>
          )}
        </div>
      </header>

      <AboutSection title={t('How to connect')}>
        <div className='bg-muted flex items-center gap-3 rounded-lg py-4 pr-3 pl-5'>
          <code className='min-w-0 flex-1 font-mono text-base wrap-anywhere md:text-2xl'>
            {baseUrl.slice(0, -'/v1'.length)}
            <wbr />
            /v1
          </code>
          <CopyButton
            value={baseUrl}
            size='icon'
            className='hover:bg-background size-10'
            iconClassName='size-5'
            aria-label={t('Copy base URL')}
          />
        </div>
        <p className='text-muted-foreground mt-4 leading-7'>
          {t(
            'Use this as the base URL in any OpenAI-compatible tool or SDK. The rest of your code stays the same.'
          )}
        </p>
      </AboutSection>

      {canReadPricing && <ModelProviders />}

      <AboutSection title={t('Billing and usage')}>
        <dl className='space-y-5 leading-7'>
          <div>
            <dt className='font-medium'>{t('Pay as you go')}</dt>
            <dd className='text-muted-foreground'>
              {t('You are charged for what you use.')}
            </dd>
          </div>
          {modules.pricing.enabled && (
            <div>
              <dt className='font-medium'>{t('Listed prices')}</dt>
              <dd className='text-muted-foreground'>
                {t('Model prices are listed in the model square.')}
              </dd>
            </div>
          )}
          <div>
            <dt className='font-medium'>{t('Every request on record')}</dt>
            <dd className='text-muted-foreground'>
              {t(
                'Usage logs show the model, usage and cost of each request you make.'
              )}
            </dd>
          </div>
        </dl>
      </AboutSection>

      {(companyName || contactEmail) && (
        <AboutSection title={t('Contact us')}>
          {companyName && (
            <p className='leading-7 font-medium break-words'>{companyName}</p>
          )}
          {contactEmail && (
            <a
              href={`mailto:${contactEmail}`}
              className='leading-7 break-all underline underline-offset-4 hover:no-underline'
            >
              {contactEmail}
            </a>
          )}
        </AboutSection>
      )}

      <OpenSourceNotice />

      {user?.role === ROLE.SUPER_ADMIN && (
        <p className='border-border text-muted-foreground border-t pt-6 text-sm leading-6'>
          {t(
            'Only super admins see this note. To replace this page with your own content, fill in the About field in system settings.'
          )}{' '}
          <Link
            to='/system-settings/site/$section'
            params={{ section: 'system-info' }}
            className='text-foreground underline underline-offset-4 hover:no-underline'
          >
            {t('Open settings')}
          </Link>
        </p>
      )}
    </div>
  )
}
