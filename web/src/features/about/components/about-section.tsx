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
import { useId, type ReactNode } from 'react'

interface AboutSectionProps {
  title: string
  children: ReactNode
}

export function AboutSection(props: AboutSectionProps) {
  const titleId = useId()

  return (
    <section
      aria-labelledby={titleId}
      className='border-border grid gap-x-10 gap-y-4 border-t py-10 md:grid-cols-[11rem_minmax(0,1fr)] md:py-12'
    >
      <h2 id={titleId} className='text-base leading-7 font-semibold'>
        {props.title}
      </h2>
      <div className='min-w-0'>{props.children}</div>
    </section>
  )
}
