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

import { cn } from '@/lib/utils'

import {
  DOCS_SECTIONS,
  getDocsSectionPath,
  type DocsSectionId,
} from '../sections'

interface DocsNavProps {
  current: DocsSectionId
  className?: string
}

export function DocsNav(props: DocsNavProps) {
  const { t } = useTranslation()

  return (
    <nav aria-label={t('Table of contents')} className={props.className}>
      <ul className='space-y-1'>
        {DOCS_SECTIONS.map((section) => {
          const isCurrent = section.id === props.current
          return (
            <li key={section.id}>
              <Link
                to={getDocsSectionPath(section.id)}
                // `/docs` is a prefix of every other page's address.
                activeOptions={{ exact: true }}
                className={cn(
                  'focus-visible:ring-ring/50 block rounded-md px-3 py-2 text-sm leading-5 transition-colors outline-none focus-visible:ring-3',
                  isCurrent
                    ? 'bg-muted text-foreground font-medium'
                    : 'text-muted-foreground hover:bg-muted/60 hover:text-foreground'
                )}
              >
                {t(section.titleKey)}
              </Link>
            </li>
          )
        })}
      </ul>
    </nav>
  )
}
