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
import {
  getCoreRowModel,
  useReactTable,
  type ColumnDef,
} from '@tanstack/react-table'
import { render, screen } from '@testing-library/react'
import { expect, test } from 'vitest'

import { DataTableView } from '../data-table-view'

interface Row {
  name: string
}

const columns: ColumnDef<Row>[] = [
  { accessorKey: 'name', header: 'Name', size: 1800 },
]

function WideTable(props: { rows: Row[]; splitHeader: boolean }) {
  const table = useReactTable({
    data: props.rows,
    columns,
    getCoreRowModel: getCoreRowModel(),
  })
  return (
    <DataTableView
      table={table}
      splitHeader={props.splitHeader}
      emptyTitle='No API Keys Found'
      containerProps={{ 'aria-label': 'Keys table' }}
    />
  )
}

// jsdom has no layout. The message is centred in the visible area when it is
// as wide as the scroll area and stays at its left edge while the wider table
// scrolls; the real positions are checked in a browser.
test.each([true, false])(
  'the empty message follows the visible area of a wide table (split header: %s)',
  (splitHeader) => {
    render(<WideTable rows={[]} splitHeader={splitHeader} />)

    const message = screen
      .getByText('No API Keys Found')
      .closest('[data-slot=empty]')
    expect(message).toHaveClass('sticky', 'left-0', 'w-[100cqw]')
    expect(message?.closest('.\\@container')).toContainElement(
      screen.getByRole('table')
    )
  }
)

test('a table with rows keeps its natural width', () => {
  render(<WideTable rows={[{ name: 'first-key' }]} splitHeader={false} />)

  expect(
    screen.getByText('first-key').closest('.\\@container')
  ).not.toBeInTheDocument()
})
