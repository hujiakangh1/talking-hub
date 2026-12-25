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
export const DOCS_SECTIONS = [
  { id: 'quick-start', titleKey: 'Quick start' },
  { id: 'tools', titleKey: 'Connect your tools' },
  { id: 'api', titleKey: 'API examples' },
  { id: 'billing', titleKey: 'Billing and usage' },
  { id: 'errors', titleKey: 'Common errors' },
] as const

export type DocsSectionId = (typeof DOCS_SECTIONS)[number]['id']

/** The page shown at `/docs` itself; it has no address of its own. */
export const DOCS_DEFAULT_SECTION: DocsSectionId = 'quick-start'

export function isDocsSectionId(value: string): value is DocsSectionId {
  return DOCS_SECTIONS.some((section) => section.id === value)
}

export function getDocsSectionPath(id: DocsSectionId): string {
  return id === DOCS_DEFAULT_SECTION ? '/docs' : `/docs/${id}`
}
