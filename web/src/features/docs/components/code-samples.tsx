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
  CodeBlock,
  CodeBlockCopyButton,
} from '@/components/ai-elements/code-block'
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs'

import type { CodeSample } from '../lib/code-samples'

export function CodeSampleBlock(props: { sample: CodeSample }) {
  return (
    <CodeBlock
      code={props.sample.code}
      language={props.sample.language}
      title={props.sample.label}
      enableCollapse={false}
      className='my-0 pl-4'
    >
      <CodeBlockCopyButton className='bg-background/80' />
    </CodeBlock>
  )
}

/** The same request in several languages, one tab each. */
export function CodeSampleTabs(props: { samples: CodeSample[] }) {
  return (
    <Tabs defaultValue={props.samples[0].label}>
      <TabsList>
        {props.samples.map((sample) => (
          <TabsTrigger
            key={sample.label}
            value={sample.label}
            className='px-2.5'
          >
            {sample.label}
          </TabsTrigger>
        ))}
      </TabsList>
      {props.samples.map((sample) => (
        <TabsContent key={sample.label} value={sample.label}>
          <CodeSampleBlock sample={sample} />
        </TabsContent>
      ))}
    </Tabs>
  )
}
