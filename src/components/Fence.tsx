import { codeToHtml } from 'shiki'

import { Mermaid } from '@/components/Mermaid'

type Purity = 'g' | 'y' | 'r'

const RANK: Record<Purity, number> = { g: 1, y: 2, r: 3 }
const NAMES: Record<Purity, string> = { g: 'Logic', y: 'State', r: 'Effects' }
const BAR: Record<Purity, string> = {
  g: 'bg-[#3fb950]',
  y: 'bg-[#d29922]',
  r: 'bg-[#f85149]',
}

// A `+purity` fence carries a marker column: every line starts with G, Y, R
// or a dot, then a space. G is logic, Y is state, R is effects, a dot is
// neither. A function takes the worst colour of any line in it.
function parsePurity(source: string) {
  const raw = source.trimEnd().split('\n')
  const code = raw.map((line) => line.slice(2))
  const own = raw.map((line) => {
    const mark = line.charAt(0).toLowerCase()
    return mark in RANK ? (mark as Purity) : null
  })
  const fn: (Purity | null)[] = code.map(() => null)

  code.forEach((line, start) => {
    const def = /^(\s*)def\b/.exec(line)
    if (!def) return

    let end = code.indexOf(`${def[1]}end`, start)
    if (end === -1) end = start

    let worst: Purity | null = null
    for (let i = start; i <= end; i++) {
      const mark = own[i]
      if (mark && (!worst || RANK[mark] > RANK[worst])) worst = mark
    }
    for (let i = start; i <= end; i++) fn[i] = worst
  })

  return { code: code.join('\n'), own, fn }
}

function PurityBar({
  label,
  marks,
}: {
  label: string
  marks: (Purity | null)[]
}) {
  const counted = marks.filter((mark) => mark !== null)
  const share = (purity: Purity) =>
    Math.round(
      (100 * counted.filter((mark) => mark === purity).length) /
        counted.length,
    )

  return (
    <div className="flex items-center gap-3">
      <span className="w-24 shrink-0">{label}</span>
      <span className="flex h-2 grow overflow-hidden rounded-full bg-slate-200 dark:bg-slate-700">
        {(['g', 'y', 'r'] as const).map((purity) => (
          <span
            key={purity}
            className={BAR[purity]}
            style={{ width: `${share(purity)}%` }}
          />
        ))}
      </span>
      <span className="w-56 shrink-0 tabular-nums">
        {(['g', 'y', 'r'] as const)
          .map((purity) => `${NAMES[purity]} ${share(purity)}%`)
          .join(' · ')}
      </span>
    </div>
  )
}

async function PurityFence({
  children,
  language,
}: {
  children: string
  language: string
}) {
  const { code, own, fn } = parsePurity(children)

  const html = await codeToHtml(code, {
    lang: language,
    theme: 'github-dark',
    transformers: [
      {
        line(node, line) {
          const mark = own[line - 1]
          const enclosing = fn[line - 1]
          if (mark) node.properties['data-own'] = mark
          if (enclosing) node.properties['data-fn'] = enclosing
        },
      },
    ],
  })

  return (
    <figure className="purity my-8">
      <div dangerouslySetInnerHTML={{ __html: html }} />
      <figcaption className="not-prose mt-3 space-y-1 text-xs text-slate-500 dark:text-slate-400">
        <PurityBar label="By line" marks={own} />
        <PurityBar
          label="By function"
          marks={own.map((mark, i) => (mark ? (fn[i] ?? mark) : null))}
        />
      </figcaption>
    </figure>
  )
}

export async function Fence({
  children,
  language,
}: {
  children: string
  language?: string
}) {
  if (language === 'mermaid') {
    return <Mermaid chart={children} />
  }

  if (language === 'dataflow') {
    return <Mermaid chart={children} variant="dataflow" />
  }

  if (language?.endsWith('+purity')) {
    return (
      <PurityFence language={language.replace('+purity', '')}>
        {children}
      </PurityFence>
    )
  }

  const html = await codeToHtml(children.trimEnd(), {
    lang: language || 'text',
    theme: 'github-dark',
  })

  return <div dangerouslySetInnerHTML={{ __html: html }} />
}
