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
import { ArrowLeft, ArrowRight, ChevronDown } from 'lucide-react'
import type { ComponentType } from 'react'
import { useTranslation } from 'react-i18next'

import { PublicLayout } from '@/components/layout'
import { buttonVariants } from '@/components/ui/button'
import {
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
} from '@/components/ui/collapsible'
import { cn } from '@/lib/utils'

import { ApiExamples } from './components/api-examples'
import { Billing } from './components/billing'
import { CommonErrors } from './components/common-errors'
import { DocsExternalLink } from './components/docs-content'
import { DocsNav } from './components/docs-nav'
import { QuickStart } from './components/quick-start'
import { Tools } from './components/tools'
import {
  DOCS_SECTIONS,
  getDocsSectionPath,
  type DocsSectionId,
} from './sections'

const SECTION_CONTENT: Record<DocsSectionId, ComponentType> = {
  'quick-start': QuickStart,
  tools: Tools,
  api: ApiExamples,
  billing: Billing,
  errors: CommonErrors,
}

export function Docs(props: { section: DocsSectionId }) {
  const { t } = useTranslation()
  const Content = SECTION_CONTENT[props.section]
  const index = DOCS_SECTIONS.findIndex(({ id }) => id === props.section)
  const previous = DOCS_SECTIONS[index - 1]
  const next = DOCS_SECTIONS[index + 1]

  return (
    <PublicLayout>
      <div className='mx-auto grid max-w-5xl gap-x-12 gap-y-8 pt-4 pb-16 md:pt-10 lg:grid-cols-[13rem_minmax(0,1fr)]'>
        <DocsNav
          current={props.section}
          className='sticky top-24 hidden self-start lg:block'
        />
        <Collapsible key={props.section} className='lg:hidden'>
          <CollapsibleTrigger
            className={cn(
              buttonVariants({ variant: 'outline' }),
              'group h-10 w-full justify-between px-3'
            )}
          >
            {t('Table of contents')}
            <ChevronDown
              aria-hidden='true'
              className='transition-transform group-data-panel-open:rotate-180'
            />
          </CollapsibleTrigger>
          <CollapsibleContent>
            <DocsNav current={props.section} className='pt-2' />
          </CollapsibleContent>
        </Collapsible>

        <div className='min-w-0'>
          <Content key={props.section} />

          <div className='border-border mt-14 flex flex-wrap justify-between gap-3 border-t pt-6'>
            {previous && (
              <Link
                to={getDocsSectionPath(previous.id)}
                className={buttonVariants({ variant: 'ghost' })}
              >
                <ArrowLeft aria-hidden='true' />
                {t(previous.titleKey)}
              </Link>
            )}
            {next && (
              <Link
                to={getDocsSectionPath(next.id)}
                className={cn(buttonVariants({ variant: 'ghost' }), 'ml-auto')}
              >
                {t(next.titleKey)}
                <ArrowRight aria-hidden='true' />
              </Link>
            )}
          </div>

          <p className='text-muted-foreground mt-8 text-sm leading-6'>
            {t('This site is built on open-source software:')}{' '}
            <DocsExternalLink href='https://github.com/QuantumNous/new-api'>
              New API
            </DocsExternalLink>
            {' · '}
            <DocsExternalLink href='https://docs.newapi.pro'>
              {t('New API documentation')}
            </DocsExternalLink>
          </p>
        </div>
      </div>
    </PublicLayout>
  )
}
