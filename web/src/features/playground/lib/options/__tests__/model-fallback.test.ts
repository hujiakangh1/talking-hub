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
import { describe, expect, test } from 'vitest'

import { getModelFallback } from '../playground-option-utils'

function toOptions(models: string[]) {
  return models.map((model) => ({ label: model, value: model }))
}

describe('getModelFallback', () => {
  test.each([
    ['keeps a selected model that is available', ['glm-5', 'o3'], 'o3', null],
    ['prefers GLM over earlier models', ['o3', 'glm-5'], 'gpt-4o', 'glm-5'],
    [
      'recognizes a vendor-prefixed GLM name',
      ['o3', 'zai-org/GLM-4.5-FP8'],
      '',
      'zai-org/GLM-4.5-FP8',
    ],
    ['uses the first model when GLM is absent', ['o3', 'o1'], 'gpt-4o', 'o3'],
    ['returns nothing when no model is available', [], 'gpt-4o', null],
  ])('%s', (_name, models, currentModel, expected) => {
    expect(getModelFallback(toOptions(models), currentModel)).toBe(expected)
  })
})
