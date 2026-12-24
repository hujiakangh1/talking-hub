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
import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'

import { Skeleton } from '@/components/ui/skeleton'
import { usePricingData } from '@/features/pricing/hooks/use-pricing-data'
import { toIntlLocale } from '@/i18n/languages'
import { formatNumber } from '@/lib/format'
import { getLobeIcon } from '@/lib/lobe-icon'

import { AboutSection } from './about-section'

/** Providers in the model square, with the number of models this visitor sees. */
export function ModelProviders() {
  const { t, i18n } = useTranslation()
  const { models, isLoading } = usePricingData()
  const locale = toIntlLocale(i18n.resolvedLanguage || i18n.language)

  const providers = useMemo(() => {
    const byName = new Map<string, { icon?: string; count: number }>()
    for (const model of models) {
      if (!model.vendor_name) continue
      const provider = byName.get(model.vendor_name)
      if (provider) {
        provider.count += 1
      } else {
        byName.set(model.vendor_name, { icon: model.vendor_icon, count: 1 })
      }
    }
    return [...byName]
      .map(([name, provider]) => ({ name, ...provider }))
      .sort((a, b) => b.count - a.count || a.name.localeCompare(b.name))
  }, [models])

  if (!isLoading && providers.length === 0) return null

  return (
    <AboutSection title={t('Model providers')}>
      <p className='text-muted-foreground leading-7'>
        {t('The number of models available from each provider.')}
      </p>
      {isLoading ? (
        <Skeleton className='mt-5 h-24 w-full' />
      ) : (
        <ul className='mt-4 grid gap-x-10 sm:grid-cols-2'>
          {providers.map((provider) => (
            <li key={provider.name}>
              <Link
                to='/pricing'
                search={{ vendor: provider.name }}
                className='hover:bg-muted focus-visible:ring-ring/50 -mx-2 flex items-center gap-3 rounded-md px-2 py-2.5 transition-colors outline-none focus-visible:ring-3'
              >
                <span aria-hidden='true' className='flex size-5 shrink-0'>
                  {getLobeIcon(provider.icon, 20)}
                </span>
                <span className='min-w-0 flex-1 truncate'>{provider.name}</span>
                <span className='text-muted-foreground tabular-nums'>
                  {formatNumber(provider.count, locale)}
                </span>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </AboutSection>
  )
}
