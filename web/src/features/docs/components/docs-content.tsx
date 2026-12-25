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
import { useId, type ReactElement, type ReactNode } from 'react'
import { Trans, useTranslation } from 'react-i18next'

import { CopyButton } from '@/components/copy-button'

const LINK_CLASS =
  'text-foreground font-medium underline underline-offset-4 hover:no-underline'

interface DocsPageProps {
  title: string
  intro: string
  children: ReactNode
}

export function DocsPage(props: DocsPageProps) {
  return (
    <>
      <header>
        <h1 className='text-3xl leading-tight font-semibold tracking-tight text-balance md:text-4xl'>
          {props.title}
        </h1>
        <p className='text-muted-foreground mt-3 text-lg leading-8 text-pretty'>
          {props.intro}
        </p>
      </header>
      {props.children}
    </>
  )
}

interface DocsSectionProps {
  title: string
  children: ReactNode
}

export function DocsSection(props: DocsSectionProps) {
  const titleId = useId()

  return (
    <section
      aria-labelledby={titleId}
      className='border-border mt-10 space-y-4 border-t pt-8'
    >
      <h2 id={titleId} className='text-xl leading-7 font-semibold'>
        {props.title}
      </h2>
      {props.children}
    </section>
  )
}

export function DocsExternalLink(props: { href: string; children: ReactNode }) {
  return (
    <a
      href={props.href}
      target='_blank'
      rel='noopener noreferrer'
      className={LINK_CLASS}
    >
      {props.children}
    </a>
  )
}

interface DocsTextProps {
  /** Translation key; may contain the tags below and those in `components`. */
  i18nKey: string
  components?: Record<string, ReactElement>
}

/**
 * A paragraph that can mention console pages by the name they have in the
 * sidebar: `<keys/>`, `<wallet/>`, `<logs/>` and `<square/>` become links.
 */
export function DocsText(props: DocsTextProps) {
  const { t } = useTranslation()

  return (
    <p className='text-muted-foreground leading-7'>
      <Trans
        t={t}
        i18nKey={props.i18nKey}
        components={{
          keys: (
            <Link to='/keys' className={LINK_CLASS}>
              {t('API Keys')}
            </Link>
          ),
          wallet: (
            <Link to='/wallet' className={LINK_CLASS}>
              {t('Wallet')}
            </Link>
          ),
          logs: (
            <Link
              to='/usage-logs/$section'
              params={{ section: 'common' }}
              className={LINK_CLASS}
            >
              {t('Usage Logs')}
            </Link>
          ),
          square: (
            <Link to='/pricing' className={LINK_CLASS}>
              {t('Model Square')}
            </Link>
          ),
          ...props.components,
        }}
      />
    </p>
  )
}

/** The name of a button or field, as the console shows it. */
export function DocsUiLabel(props: { children: ReactNode }) {
  return (
    <strong className='text-foreground font-medium'>{props.children}</strong>
  )
}

export function DocsAddress(props: { value: string }) {
  const { t } = useTranslation()

  return (
    <div className='bg-muted flex items-center gap-3 rounded-lg py-2 pr-2 pl-4'>
      <code className='min-w-0 flex-1 font-mono text-sm wrap-anywhere'>
        {props.value}
      </code>
      <CopyButton
        value={props.value}
        className='hover:bg-background'
        aria-label={t('Copy base URL')}
      />
    </div>
  )
}
