import { nodes as defaultNodes, Tag } from '@markdoc/markdoc'
import { slugifyWithCounter } from '@sindresorhus/slugify'
import yaml from 'js-yaml'

import { DocsLayout } from '@/components/DocsLayout'
import { Fence } from '@/components/Fence'

let documentSlugifyMap = new Map()

// Each article's own glossary, from its frontmatter, for the {% term %} tag.
export const articleGlossaries = new WeakMap()

const nodes = {
  document: {
    ...defaultNodes.document,
    render: DocsLayout,
    transform(node, config) {
      documentSlugifyMap.set(config, slugifyWithCounter())

      let frontmatter = yaml.load(node.attributes.frontmatter)
      articleGlossaries.set(config, frontmatter?.glossary ?? {})

      return new Tag(
        this.render,
        {
          frontmatter,
          nodes: node.children,
        },
        node.transformChildren(config),
      )
    },
  },
  heading: {
    ...defaultNodes.heading,
    transform(node, config) {
      let slugify = documentSlugifyMap.get(config)
      let attributes = node.transformAttributes(config)
      let children = node.transformChildren(config)
      let text = children.filter((child) => typeof child === 'string').join(' ')
      let id = attributes.id ?? slugify(text)

      return new Tag(
        `h${node.attributes.level}`,
        { ...attributes, id },
        children,
      )
    },
  },
  th: {
    ...defaultNodes.th,
    attributes: {
      ...defaultNodes.th.attributes,
      scope: {
        type: String,
        default: 'col',
      },
    },
  },
  fence: {
    render: Fence,
    attributes: {
      language: {
        type: String,
      },
    },
  },
  link: {
    ...defaultNodes.link,
    transform(node, config) {
      let attributes = node.transformAttributes(config)
      let children = node.transformChildren(config)

      // Prefix href with basePath if it starts with /
      if (attributes.href && attributes.href.startsWith('/')) {
        const basePath = process.env.NEXT_PUBLIC_BASE_PATH || ''
        attributes.href = `${basePath}${attributes.href}`
      }

      return new Tag('a', attributes, children)
    },
  },
  image: {
    ...defaultNodes.image,
    transform(node, config) {
      let attributes = node.transformAttributes(config)
      let children = node.transformChildren(config)

      // Prefix src with basePath if it starts with /
      if (attributes.src && attributes.src.startsWith('/')) {
        const basePath = process.env.NEXT_PUBLIC_BASE_PATH || ''
        attributes.src = `${basePath}${attributes.src}`
      }

      return new Tag('img', attributes, children)
    },
  },
}

export default nodes
