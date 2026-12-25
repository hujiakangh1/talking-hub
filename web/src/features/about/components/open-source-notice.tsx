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
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'

import { AboutSection } from './about-section'

function ExternalLink(props: { href: string; children: ReactNode }) {
  return (
    <a
      href={props.href}
      target='_blank'
      rel='noopener noreferrer'
      className='text-foreground underline underline-offset-4 hover:no-underline'
    >
      {props.children}
    </a>
  )
}

export function OpenSourceNotice() {
  const { t } = useTranslation()
  const currentYear = new Date().getFullYear()

  return (
    <AboutSection title={t('Open-source notice')}>
      <div className='text-muted-foreground space-y-2 text-sm leading-6 break-words'>
        <p>
          {t('New API Project Repository:')}{' '}
          <ExternalLink href='https://github.com/QuantumNous/new-api'>
            {t('https://github.com/QuantumNous/new-api')}
          </ExternalLink>
        </p>
        <p>
          <ExternalLink href='https://github.com/QuantumNous/new-api'>
            {t('NewAPI')}
          </ExternalLink>{' '}
          © {currentYear}{' '}
          <ExternalLink href='https://github.com/QuantumNous'>
            {t('QuantumNous')}
          </ExternalLink>{' '}
          {t('| Based on')}{' '}
          <ExternalLink href='https://github.com/songquanpeng/one-api'>
            {t('One API')}
          </ExternalLink>{' '}
          © 2023{' '}
          <ExternalLink href='https://github.com/songquanpeng'>
            {t('JustSong')}
          </ExternalLink>
        </p>
        <p>
          {t('This project must be used in compliance with the')}{' '}
          <ExternalLink href='https://github.com/QuantumNous/new-api/blob/main/LICENSE'>
            {t('AGPL v3.0 License')}
          </ExternalLink>
          .
        </p>
      </div>
    </AboutSection>
  )
}
