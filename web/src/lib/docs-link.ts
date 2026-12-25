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
/** Path of the documentation that ships with the site. */
const BUILT_IN_DOCS_PATH = '/docs'

export type DocsLink = { href: string; external: boolean }

/**
 * Where the site's "Docs" links lead: the address an administrator configured,
 * or the built-in documentation when there is none.
 */
export function resolveDocsLink(configured: unknown): DocsLink {
  const href = typeof configured === 'string' ? configured.trim() : ''
  if (!href) return { href: BUILT_IN_DOCS_PATH, external: false }
  return { href, external: !/^\/(?!\/)/.test(href) }
}
