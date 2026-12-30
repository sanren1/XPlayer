/**
 * Pure TypeScript tolerant HTML parser and Kazumi-compatible XPath subset evaluator.
 * Zero external dependencies; safe for ArkTS and Node.js verification scripts.
 */

export interface HtmlNode {
  readonly type: 'document' | 'element' | 'text';
  readonly tag: string;
  readonly attrs: Record<string, string>;
  readonly children: Array<HtmlNode>;
  readonly text: string;
  parent?: HtmlNode;
}

const VOID_TAGS: ReadonlySet<string> = new Set<string>([
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
  'link', 'meta', 'param', 'source', 'track', 'wbr'
]);

const RAW_TEXT_TAGS: ReadonlySet<string> = new Set<string>(['script', 'style', 'noscript', 'textarea']);
const RAW_TEXT_CLOSE_RES: Record<string, RegExp> = {
  'script': /<\/script\s*>/gi,
  'style': /<\/style\s*>/gi,
  'noscript': /<\/noscript\s*>/gi,
  'textarea': /<\/textarea\s*>/gi
};
const MAX_DESCENDANT_VISITS: number = 50000;

interface VisitBudget {
  remaining: number;
}

function getAttr(attrs: Record<string, string>, name: string): string | undefined {
  return Object.prototype.hasOwnProperty.call(attrs, name) ? attrs[name] : undefined;
}

const LIST_CONTAINERS: ReadonlySet<string> = new Set<string>(['ul', 'ol', 'menu']);
const DEF_CONTAINERS: ReadonlySet<string> = new Set<string>(['dl']);
const TABLE_ROW_CONTAINERS: ReadonlySet<string> = new Set<string>(['table', 'tbody', 'thead', 'tfoot']);
const TABLE_CELL_CONTAINERS: ReadonlySet<string> = new Set<string>(['tr', 'table']);
const BLOCK_CLOSE_P_TAGS: ReadonlySet<string> = new Set<string>([
  'p', 'div', 'ul', 'ol', 'dl', 'table', 'section', 'article',
  'header', 'footer', 'main', 'nav', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'form'
]);
const P_SCOPE_BARRIERS: ReadonlySet<string> = new Set<string>([
  'div', 'ul', 'ol', 'dl', 'table', 'section', 'article',
  'header', 'footer', 'main', 'nav', 'form', 'li', 'td', 'th', 'dt', 'dd'
]);
const A_SCOPE_BARRIERS: ReadonlySet<string> = new Set<string>([
  'p', 'div', 'ul', 'ol', 'dl', 'table', 'section', 'article',
  'header', 'footer', 'main', 'nav', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'form',
  'li', 'td', 'th', 'dt', 'dd'
]);

const UNSAFE_URL_SCHEME_RE: RegExp = /^(?:javascript|data|vbscript|mailto|about|blob|file):/i;

function closeImplicitTags(stack: Array<HtmlNode>, newTag: string): void {
  if (newTag === 'li') {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'li') {
        stack.length = i;
        return;
      }
      if (LIST_CONTAINERS.has(t)) return;
    }
    return;
  }
  if (newTag === 'dt' || newTag === 'dd') {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'dt' || t === 'dd') {
        stack.length = i;
        return;
      }
      if (DEF_CONTAINERS.has(t)) return;
    }
    return;
  }
  if (newTag === 'tr') {
    let closeIdx: number = -1;
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'tr' || t === 'td' || t === 'th') {
        closeIdx = i;
      } else if (TABLE_ROW_CONTAINERS.has(t)) {
        break;
      }
    }
    if (closeIdx >= 1) stack.length = closeIdx;
    return;
  }
  if (newTag === 'td' || newTag === 'th') {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'td' || t === 'th') {
        stack.length = i;
        return;
      }
      if (TABLE_CELL_CONTAINERS.has(t)) return;
    }
    return;
  }
  if (newTag === 'option') {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'option') {
        stack.length = i;
        return;
      }
      if (t === 'select') return;
    }
    return;
  }
  if (newTag === 'a') {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'a') {
        stack.length = i;
        return;
      }
      if (A_SCOPE_BARRIERS.has(t)) return;
    }
    return;
  }
  if (BLOCK_CLOSE_P_TAGS.has(newTag)) {
    for (let i: number = stack.length - 1; i >= 1; i--) {
      const t: string = stack[i].tag;
      if (t === 'p') {
        stack.length = i;
        return;
      }
      if (P_SCOPE_BARRIERS.has(t)) return;
    }
  }
}

export function decodeHtmlEntities(input: string): string {
  if (!input.includes('&')) return input;
  return input.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, (match: string, entity: string): string => {
    if (entity.startsWith('#x') || entity.startsWith('#X')) {
      const code: number = parseInt(entity.slice(2), 16);
      return Number.isFinite(code) && code >= 0 && code <= 0x10ffff ? String.fromCodePoint(code) : match;
    }
    if (entity.startsWith('#')) {
      const code: number = parseInt(entity.slice(1), 10);
      return Number.isFinite(code) && code >= 0 && code <= 0x10ffff ? String.fromCodePoint(code) : match;
    }
    const lower: string = entity.toLowerCase();
    if (lower === 'amp') return '&';
    if (lower === 'lt') return '<';
    if (lower === 'gt') return '>';
    if (lower === 'quot') return '"';
    if (lower === 'apos') return '\'';
    if (lower === 'nbsp') return ' ';
    return match;
  });
}

function isNameChar(ch: string): boolean {
  const code: number = ch.charCodeAt(0);
  return (code >= 48 && code <= 57) ||
    (code >= 65 && code <= 90) ||
    (code >= 97 && code <= 122) ||
    ch === '-' || ch === '_' || ch === ':' || ch === '.';
}

function isWhitespace(ch: string): boolean {
  return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\f';
}

interface ParsedOpenTag {
  readonly tag: string;
  readonly attrs: Record<string, string>;
  readonly selfClosing: boolean;
  readonly endPos: number;
}

function parseOpenTag(html: string, start: number): ParsedOpenTag | undefined {
  const len: number = html.length;
  let pos: number = start + 1;
  while (pos < len && isWhitespace(html.charAt(pos))) pos++;
  const tagStart: number = pos;
  while (pos < len && isNameChar(html.charAt(pos))) pos++;
  if (pos === tagStart) return undefined;
  const tag: string = html.slice(tagStart, pos).toLowerCase();
  const attrs: Record<string, string> = {};
  let selfClosing: boolean = false;

  while (pos < len) {
    while (pos < len && isWhitespace(html.charAt(pos))) pos++;
    if (pos >= len) break;
    const ch: string = html.charAt(pos);
    if (ch === '>') {
      pos++;
      break;
    }
    if (ch === '/' && pos + 1 < len && html.charAt(pos + 1) === '>') {
      selfClosing = true;
      pos += 2;
      break;
    }
    const attrStart: number = pos;
    while (pos < len && !isWhitespace(html.charAt(pos)) && html.charAt(pos) !== '=' &&
      html.charAt(pos) !== '>' && !(html.charAt(pos) === '/' && pos + 1 < len && html.charAt(pos + 1) === '>')) {
      pos++;
    }
    if (pos === attrStart) {
      pos++;
      continue;
    }
    const attrName: string = html.slice(attrStart, pos).toLowerCase();
    while (pos < len && isWhitespace(html.charAt(pos))) pos++;
    let attrValue: string = '';
    if (pos < len && html.charAt(pos) === '=') {
      pos++;
      while (pos < len && isWhitespace(html.charAt(pos))) pos++;
      if (pos < len) {
        const quote: string = html.charAt(pos);
        if (quote === '"' || quote === '\'') {
          pos++;
          const valStart: number = pos;
          while (pos < len && html.charAt(pos) !== quote) pos++;
          attrValue = decodeHtmlEntities(html.slice(valStart, pos));
          if (pos < len) pos++;
        } else {
          const valStart: number = pos;
          while (pos < len && !isWhitespace(html.charAt(pos)) && html.charAt(pos) !== '>') pos++;
          attrValue = decodeHtmlEntities(html.slice(valStart, pos));
        }
      }
    }
    if (attrName !== '__proto__' && !Object.prototype.hasOwnProperty.call(attrs, attrName)) {
      attrs[attrName] = attrValue;
    }
  }

  return { tag, attrs, selfClosing: selfClosing || VOID_TAGS.has(tag), endPos: pos };
}

export function parseHtmlDocument(html: string): HtmlNode {
  const root: HtmlNode = {
    type: 'document',
    tag: '#document',
    attrs: {},
    children: [],
    text: ''
  };
  const stack: Array<HtmlNode> = [root];
  const len: number = html.length;
  let pos: number = 0;

  while (pos < len) {
    const lt: number = html.indexOf('<', pos);
    if (lt < 0) {
      const tail: string = decodeHtmlEntities(html.slice(pos));
      if (tail.length > 0) {
        const textNode: HtmlNode = {
          type: 'text',
          tag: '#text',
          attrs: {},
          children: [],
          text: tail,
          parent: stack[stack.length - 1]
        };
        stack[stack.length - 1].children.push(textNode);
      }
      break;
    }

    if (lt > pos) {
      const chunk: string = decodeHtmlEntities(html.slice(pos, lt));
      if (chunk.length > 0) {
        const textNode: HtmlNode = {
          type: 'text',
          tag: '#text',
          attrs: {},
          children: [],
          text: chunk,
          parent: stack[stack.length - 1]
        };
        stack[stack.length - 1].children.push(textNode);
      }
    }

    if (html.startsWith('<!--', lt)) {
      const endComment: number = html.indexOf('-->', lt + 4);
      pos = endComment >= 0 ? endComment + 3 : len;
      continue;
    }

    if (html.charAt(lt + 1) === '!' || html.charAt(lt + 1) === '?') {
      const gt: number = html.indexOf('>', lt + 2);
      pos = gt >= 0 ? gt + 1 : len;
      continue;
    }

    if (html.charAt(lt + 1) === '/') {
      const gt: number = html.indexOf('>', lt + 2);
      const rawClose: string = html.slice(lt + 2, gt >= 0 ? gt : len).trim().toLowerCase();
      const closeTag: string = rawClose.split(/\s+/)[0] ?? '';
      if (closeTag.length > 0) {
        for (let i: number = stack.length - 1; i >= 1; i--) {
          if (stack[i].tag === closeTag) {
            stack.length = i;
            break;
          }
        }
      }
      pos = gt >= 0 ? gt + 1 : len;
      continue;
    }

    const parsed: ParsedOpenTag | undefined = parseOpenTag(html, lt);
    if (parsed === undefined) {
      pos = lt + 1;
      continue;
    }

    pos = parsed.endPos;
    if (RAW_TEXT_TAGS.has(parsed.tag)) {
      if (!parsed.selfClosing) {
        const closeRe: RegExp | undefined = Object.prototype.hasOwnProperty.call(RAW_TEXT_CLOSE_RES, parsed.tag)
          ? RAW_TEXT_CLOSE_RES[parsed.tag]
          : undefined;
        if (closeRe !== undefined) {
          closeRe.lastIndex = pos;
          const match: RegExpExecArray | null = closeRe.exec(html);
          pos = match !== null ? match.index + match[0].length : len;
        } else {
          pos = len;
        }
      }
      continue;
    }

    closeImplicitTags(stack, parsed.tag);
    const element: HtmlNode = {
      type: 'element',
      tag: parsed.tag,
      attrs: parsed.attrs,
      children: [],
      text: '',
      parent: stack[stack.length - 1]
    };
    stack[stack.length - 1].children.push(element);
    if (!parsed.selfClosing) {
      stack.push(element);
    }
  }

  return root;
}

function normalizePathSegments(path: string): string {
  const isAbsolute: boolean = path.startsWith('/');
  const rawParts: Array<string> = path.split('/');
  const out: Array<string> = [];
  for (const part of rawParts) {
    if (part === '' || part === '.') continue;
    if (part === '..') {
      if (out.length > 0) out.pop();
    } else {
      out.push(part);
    }
  }
  const joined: string = out.join('/');
  const trailingSlash: boolean = path.endsWith('/') && joined.length > 0;
  return (isAbsolute ? '/' : '') + joined + (trailingSlash ? '/' : '');
}

const URL_CONTROL_CHAR_RE: RegExp = /[\u0000-\u001f\u007f]/;

export function normalizeUrlEncoding(url: string): string {
  return url
    .replace(/ /g, '%20')
    .replace(/[^\x00-\x7f]+/gu, (chunk: string): string => encodeURIComponent(chunk));
}

export function resolveRelativeHttpUrl(baseUrl: string, rawHref: string): string {
  const href: string = rawHref.trim();
  if (href.length === 0 || URL_CONTROL_CHAR_RE.test(href)) return '';
  if (UNSAFE_URL_SCHEME_RE.test(href)) return '';
  if (/^https?:\/\//i.test(href)) return normalizeUrlEncoding(href);

  const baseMatch: RegExpExecArray | null = /^(https?):\/\/([^/?#]+)([^?#]*)/i.exec(baseUrl.trim());
  if (baseMatch === null) return '';
  const scheme: string = baseMatch[1].toLowerCase();
  const authority: string = baseMatch[2];
  const basePath: string = baseMatch[3] || '/';

  if (href.startsWith('//')) {
    return normalizeUrlEncoding(`${scheme}:${href}`);
  }
  if (href.startsWith('?')) {
    return normalizeUrlEncoding(`${scheme}://${authority}${basePath}${href}`);
  }
  if (href.startsWith('#')) {
    return '';
  }

  const hashIdx: number = href.indexOf('#');
  const withoutHash: string = hashIdx >= 0 ? href.slice(0, hashIdx) : href;
  const queryIdx: number = withoutHash.indexOf('?');
  const pathPart: string = queryIdx >= 0 ? withoutHash.slice(0, queryIdx) : withoutHash;
  const queryPart: string = queryIdx >= 0 ? withoutHash.slice(queryIdx) : '';

  if (pathPart.startsWith('/')) {
    return normalizeUrlEncoding(`${scheme}://${authority}${normalizePathSegments(pathPart)}${queryPart}`);
  }
  const lastSlash: number = basePath.lastIndexOf('/');
  const baseDir: string = lastSlash >= 0 ? basePath.slice(0, lastSlash + 1) : '/';
  return normalizeUrlEncoding(`${scheme}://${authority}${normalizePathSegments(baseDir + pathPart)}${queryPart}`);
}

function collectText(node: HtmlNode, out: Array<string>): void {
  if (node.type === 'text') {
    out.push(node.text);
    return;
  }
  for (const child of node.children) {
    collectText(child, out);
  }
}

export function getNodeText(node: HtmlNode): string {
  if (node.type === 'text') return node.text;
  const parts: Array<string> = [];
  collectText(node, parts);
  return parts.join('');
}

function normalizeSpace(text: string): string {
  return text.replace(/\s+/g, ' ').trim();
}

function collectDescendants(
  node: HtmlNode,
  out: Array<HtmlNode>,
  includeElements: boolean,
  includeText: boolean,
  budget: VisitBudget
): void {
  for (const child of node.children) {
    if (budget.remaining <= 0) return;
    budget.remaining -= 1;
    if (child.type === 'element' && includeElements) out.push(child);
    if (child.type === 'text' && includeText) out.push(child);
    if (child.type === 'element' && budget.remaining > 0) {
      collectDescendants(child, out, includeElements, includeText, budget);
    }
  }
}

function splitTopLevel(expr: string, sep: string): Array<string> {
  const parts: Array<string> = [];
  let start: number = 0;
  let quote: string = '';
  let bracketDepth: number = 0;
  let parenDepth: number = 0;
  for (let i: number = 0; i < expr.length; i++) {
    const ch: string = expr.charAt(i);
    if (quote.length > 0) {
      if (ch === quote) quote = '';
      continue;
    }
    if (ch === '\'' || ch === '"') {
      quote = ch;
    } else if (ch === '[') {
      bracketDepth++;
    } else if (ch === ']') {
      if (bracketDepth > 0) bracketDepth--;
    } else if (ch === '(') {
      parenDepth++;
    } else if (ch === ')') {
      if (parenDepth > 0) parenDepth--;
    } else if (bracketDepth === 0 && parenDepth === 0 && ch === sep) {
      const piece: string = expr.slice(start, i).trim();
      if (piece.length > 0) parts.push(piece);
      start = i + 1;
    }
  }
  const tail: string = expr.slice(start).trim();
  if (tail.length > 0) parts.push(tail);
  return parts;
}

function unquote(value: string): string {
  const trimmed: string = value.trim();
  if ((trimmed.startsWith('\'') && trimmed.endsWith('\'')) ||
    (trimmed.startsWith('"') && trimmed.endsWith('"'))) {
    return trimmed.slice(1, -1);
  }
  return trimmed;
}

type XPathAxis =
  | 'child'
  | 'descendant'
  | 'descendant-flat'
  | 'descendant-or-self'
  | 'self'
  | 'parent'
  | 'following-sibling'
  | 'preceding-sibling'
  | 'attr';

interface XPathStep {
  readonly axis: XPathAxis;
  readonly nodeTest: string;
  readonly predicates: Array<string>;
}

const EXPLICIT_AXIS_RE: RegExp =
  /^(child|descendant-or-self|descendant|self|parent|following-sibling|preceding-sibling|attribute)::(.*)$/i;

function parseSteps(pathExpr: string): Array<XPathStep> {
  const steps: Array<XPathStep> = [];
  let expr: string = pathExpr.trim();
  let pos: number = 0;
  const len: number = expr.length;

  while (pos < len) {
    let axis: XPathAxis = 'child';
    if (expr.startsWith('//', pos)) {
      axis = 'descendant';
      pos += 2;
    } else if (expr.charAt(pos) === '/') {
      axis = 'child';
      pos += 1;
    }
    if (pos >= len) break;

    let tokenStart: number = pos;
    let parenDepth: number = 0;
    let quote: string = '';
    while (pos < len) {
      const ch: string = expr.charAt(pos);
      if (quote.length > 0) {
        if (ch === quote) quote = '';
        pos++;
        continue;
      }
      if (ch === '\'' || ch === '"') {
        quote = ch;
        pos++;
        continue;
      }
      if (ch === '(') parenDepth++;
      else if (ch === ')' && parenDepth > 0) parenDepth--;
      else if (parenDepth === 0 && (ch === '/' || ch === '[')) break;
      pos++;
    }
    const rawTest: string = expr.slice(tokenStart, pos).trim();
    const predicates: Array<string> = [];
    while (pos < len && expr.charAt(pos) === '[') {
      pos++;
      const predStart: number = pos;
      let depth: number = 1;
      let pQuote: string = '';
      while (pos < len && depth > 0) {
        const ch: string = expr.charAt(pos);
        if (pQuote.length > 0) {
          if (ch === pQuote) pQuote = '';
        } else if (ch === '\'' || ch === '"') {
          pQuote = ch;
        } else if (ch === '[') {
          depth++;
        } else if (ch === ']') {
          depth--;
        }
        if (depth > 0) pos++;
      }
      predicates.push(expr.slice(predStart, pos).trim());
      if (pos < len && expr.charAt(pos) === ']') pos++;
    }

    const explicitMatch: RegExpExecArray | null = EXPLICIT_AXIS_RE.exec(rawTest);
    if (explicitMatch !== null) {
      const axisName: string = explicitMatch[1].toLowerCase();
      const targetTest: string = explicitMatch[2].trim().toLowerCase();
      if (targetTest.length === 0) continue;
      if (axisName === 'attribute') {
        if (axis === 'descendant') {
          steps.push({ axis: 'descendant', nodeTest: '@' + targetTest, predicates });
        } else {
          steps.push({ axis: 'attr', nodeTest: targetTest, predicates });
        }
      } else if (axisName === 'descendant') {
        steps.push({ axis: 'descendant-flat', nodeTest: targetTest, predicates });
      } else if (axisName === 'descendant-or-self') {
        steps.push({ axis: 'descendant-or-self', nodeTest: targetTest, predicates });
      } else if (axisName === 'following-sibling') {
        steps.push({ axis: 'following-sibling', nodeTest: targetTest, predicates });
      } else if (axisName === 'preceding-sibling') {
        steps.push({ axis: 'preceding-sibling', nodeTest: targetTest, predicates });
      } else if (axisName === 'self') {
        steps.push({ axis: 'self', nodeTest: targetTest, predicates });
      } else if (axisName === 'parent') {
        steps.push({ axis: 'parent', nodeTest: targetTest, predicates });
      } else {
        steps.push({ axis: 'child', nodeTest: targetTest, predicates });
      }
    } else if (rawTest === '.') {
      steps.push({ axis: 'self', nodeTest: '.', predicates });
    } else if (rawTest === '..') {
      steps.push({ axis: 'parent', nodeTest: '..', predicates });
    } else if (rawTest.startsWith('@')) {
      const attrName: string = rawTest.slice(1).toLowerCase();
      if (axis === 'descendant') {
        steps.push({ axis: 'descendant', nodeTest: '@' + attrName, predicates });
      } else {
        steps.push({ axis: 'attr', nodeTest: attrName, predicates });
      }
    } else if (rawTest.length > 0) {
      steps.push({ axis, nodeTest: rawTest.toLowerCase(), predicates });
    }
  }
  return steps;
}

function evalAtomValue(atom: string, node: HtmlNode): string {
  const trimmed: string = atom.trim();
  if ((trimmed.startsWith('\'') && trimmed.endsWith('\'')) ||
    (trimmed.startsWith('"') && trimmed.endsWith('"'))) {
    return unquote(trimmed);
  }
  if (trimmed === '.') return getNodeText(node);
  if (trimmed === 'text()') {
    const direct: Array<string> = [];
    for (const c of node.children) {
      if (c.type === 'text') direct.push(c.text);
    }
    return direct.length > 0 ? direct.join('') : (node.type === 'text' ? node.text : '');
  }
  if (trimmed.startsWith('@')) {
    return getAttr(node.attrs, trimmed.slice(1).toLowerCase()) ?? '';
  }
  const nsMatch: RegExpExecArray | null = /^normalize-space\((.*)\)$/i.exec(trimmed);
  if (nsMatch !== null) {
    const inner: string = nsMatch[1].trim();
    return normalizeSpace(inner.length === 0 ? getNodeText(node) : evalAtomValue(inner, node));
  }
  const strMatch: RegExpExecArray | null = /^string\((.*)\)$/i.exec(trimmed);
  if (strMatch !== null) {
    const inner: string = strMatch[1].trim();
    return inner.length === 0 ? getNodeText(node) : evalAtomValue(inner, node);
  }
  return queryXPathString(node, trimmed);
}

function splitLogical(expr: string, keyword: string): Array<string> {
  const parts: Array<string> = [];
  let start: number = 0;
  let quote: string = '';
  let parenDepth: number = 0;
  let bracketDepth: number = 0;
  const kwLen: number = keyword.length;
  for (let i: number = 0; i < expr.length; i++) {
    const ch: string = expr.charAt(i);
    if (quote.length > 0) {
      if (ch === quote) quote = '';
      continue;
    }
    if (ch === '\'' || ch === '"') quote = ch;
    else if (ch === '(') parenDepth++;
    else if (ch === ')' && parenDepth > 0) parenDepth--;
    else if (ch === '[') bracketDepth++;
    else if (ch === ']' && bracketDepth > 0) bracketDepth--;
    else if (parenDepth === 0 && bracketDepth === 0 &&
      i > 0 && i + kwLen < expr.length &&
      isWhitespace(expr.charAt(i - 1)) && isWhitespace(expr.charAt(i + kwLen)) &&
      expr.slice(i, i + kwLen).toLowerCase() === keyword) {
      parts.push(expr.slice(start, i).trim());
      start = i + kwLen;
      i += kwLen - 1;
    }
  }
  if (parts.length === 0) return [expr.trim()];
  parts.push(expr.slice(start).trim());
  return parts;
}

function splitTopArgs(argsText: string): Array<string> {
  return splitTopLevel(argsText, ',');
}

function splitTopComparison(expr: string): { left: string; op: string; right: string } | undefined {
  let quote: string = '';
  let bracketDepth: number = 0;
  let parenDepth: number = 0;
  for (let i: number = 0; i < expr.length; i++) {
    const ch: string = expr.charAt(i);
    if (quote.length > 0) {
      if (ch === quote) quote = '';
      continue;
    }
    if (ch === '\'' || ch === '"') {
      quote = ch;
    } else if (ch === '[') {
      bracketDepth++;
    } else if (ch === ']') {
      if (bracketDepth > 0) bracketDepth--;
    } else if (ch === '(') {
      parenDepth++;
    } else if (ch === ')') {
      if (parenDepth > 0) parenDepth--;
    } else if (bracketDepth === 0 && parenDepth === 0) {
      if (i + 1 < expr.length && expr.charAt(i + 1) === '=' &&
        (ch === '!' || ch === '*' || ch === '^' || ch === '$' || ch === '~')) {
        return {
          left: expr.slice(0, i).trim(),
          op: ch + '=',
          right: expr.slice(i + 2).trim()
        };
      }
      if (ch === '=') {
        return {
          left: expr.slice(0, i).trim(),
          op: '=',
          right: expr.slice(i + 1).trim()
        };
      }
    }
  }
  return undefined;
}

function stripOuterParens(expr: string): string {
  let cur: string = expr.trim();
  while (cur.startsWith('(') && cur.endsWith(')')) {
    let depth: number = 0;
    let quote: string = '';
    let matchedEnd: boolean = true;
    for (let i: number = 0; i < cur.length; i++) {
      const ch: string = cur.charAt(i);
      if (quote.length > 0) {
        if (ch === quote) quote = '';
        continue;
      }
      if (ch === '\'' || ch === '"') quote = ch;
      else if (ch === '(') depth++;
      else if (ch === ')') {
        depth--;
        if (depth === 0 && i < cur.length - 1) {
          matchedEnd = false;
          break;
        }
      }
    }
    if (!matchedEnd || depth !== 0) break;
    cur = cur.slice(1, -1).trim();
  }
  return cur;
}

function matchSinglePredicate(pred: string, node: HtmlNode, indexOneBased: number, total: number): boolean {
  const p: string = stripOuterParens(pred);
  if (p.length === 0) return true;

  const orParts: Array<string> = splitLogical(p, 'or');
  if (orParts.length > 1) {
    return orParts.some((part: string): boolean => matchSinglePredicate(part, node, indexOneBased, total));
  }
  const andParts: Array<string> = splitLogical(p, 'and');
  if (andParts.length > 1) {
    return andParts.every((part: string): boolean => matchSinglePredicate(part, node, indexOneBased, total));
  }

  if (/^\d+$/.test(p)) {
    return indexOneBased === parseInt(p, 10);
  }
  const lastMatch: RegExpExecArray | null = /^last\(\)\s*(?:-\s*(\d+))?$/i.exec(p);
  if (lastMatch !== null) {
    const offset: number = lastMatch[1] !== undefined ? parseInt(lastMatch[1], 10) : 0;
    return indexOneBased === total - offset;
  }

  const posMatch: RegExpExecArray | null = /^position\(\)\s*(>=|<=|!=|=|>|<)\s*(\d+)$/i.exec(p);
  if (posMatch !== null) {
    const op: string = posMatch[1];
    const target: number = parseInt(posMatch[2], 10);
    if (op === '>') return indexOneBased > target;
    if (op === '>=') return indexOneBased >= target;
    if (op === '<') return indexOneBased < target;
    if (op === '<=') return indexOneBased <= target;
    if (op === '=') return indexOneBased === target;
    if (op === '!=') return indexOneBased !== target;
  }

  const cmp = splitTopComparison(p);
  if (cmp !== undefined && cmp.left.length > 0 && cmp.right.length > 0) {
    const left: string = evalAtomValue(cmp.left, node);
    const right: string = evalAtomValue(cmp.right, node);
    if (cmp.op === '=') return left === right;
    if (cmp.op === '!=') return left !== right;
    if (cmp.op === '*=') return left.includes(right);
    if (cmp.op === '^=') return left.startsWith(right);
    if (cmp.op === '$=') return left.endsWith(right);
    if (cmp.op === '~=') return right.length > 0 && left.trim().split(/\s+/).includes(right);
    return false;
  }

  const notMatch: RegExpExecArray | null = /^not\((.*)\)$/i.exec(p);
  if (notMatch !== null) {
    return !matchSinglePredicate(notMatch[1], node, indexOneBased, total);
  }

  const startsWithMatch: RegExpExecArray | null = /^starts-with\((.*)\)$/i.exec(p);
  if (startsWithMatch !== null) {
    const args: Array<string> = splitTopArgs(startsWithMatch[1]);
    if (args.length === 2) {
      const hay: string = evalAtomValue(args[0], node);
      const prefix: string = evalAtomValue(args[1], node);
      return hay.startsWith(prefix);
    }
    return false;
  }

  const endsWithMatch: RegExpExecArray | null = /^ends-with\((.*)\)$/i.exec(p);
  if (endsWithMatch !== null) {
    const args: Array<string> = splitTopArgs(endsWithMatch[1]);
    if (args.length === 2) {
      const hay: string = evalAtomValue(args[0], node);
      const suffix: string = evalAtomValue(args[1], node);
      return hay.endsWith(suffix);
    }
    return false;
  }

  const containsMatch: RegExpExecArray | null = /^contains\((.*)\)$/i.exec(p);
  if (containsMatch !== null) {
    const args: Array<string> = splitTopArgs(containsMatch[1]);
    if (args.length === 2) {
      const hay: string = evalAtomValue(args[0], node);
      const needle: string = evalAtomValue(args[1], node);
      return hay.includes(needle);
    }
    return false;
  }

  if (p.startsWith('@')) {
    const key: string = p.slice(1).toLowerCase();
    return Object.prototype.hasOwnProperty.call(node.attrs, key);
  }

  return queryXPathNodes(node, p).length > 0;
}

function dedupeNodes(nodes: Array<HtmlNode>): Array<HtmlNode> {
  const seen: Set<HtmlNode> = new Set<HtmlNode>();
  const out: Array<HtmlNode> = [];
  for (const node of nodes) {
    if (!seen.has(node)) {
      seen.add(node);
      out.push(node);
    }
  }
  return out;
}

function matchesNodeTest(node: HtmlNode, nodeTest: string): boolean {
  if (nodeTest === 'text()') return node.type === 'text';
  if (nodeTest === 'node()') return true;
  if (nodeTest === '*') return node.type === 'element';
  return node.type === 'element' && node.tag === nodeTest;
}

function applyPredicates(nodes: Array<HtmlNode>, predicates: ReadonlyArray<string>): Array<HtmlNode> {
  let filtered: Array<HtmlNode> = nodes;
  for (const pred of predicates) {
    const total: number = filtered.length;
    const matched: Array<HtmlNode> = [];
    for (let i: number = 0; i < total; i++) {
      if (matchSinglePredicate(pred, filtered[i], i + 1, total)) {
        matched.push(filtered[i]);
      }
    }
    filtered = matched;
  }
  return filtered;
}

function evalParenthesizedPath(root: HtmlNode, pathExpr: string): Array<HtmlNode> | undefined {
  if (!pathExpr.startsWith('(')) return undefined;
  let depth: number = 0;
  let quote: string = '';
  let closeIdx: number = -1;
  for (let i: number = 0; i < pathExpr.length; i++) {
    const ch: string = pathExpr.charAt(i);
    if (quote.length > 0) {
      if (ch === quote) quote = '';
      continue;
    }
    if (ch === '\'' || ch === '"') quote = ch;
    else if (ch === '(') depth++;
    else if (ch === ')') {
      depth--;
      if (depth === 0) {
        closeIdx = i;
        break;
      }
    }
  }
  if (closeIdx <= 1) return undefined;
  const innerExpr: string = pathExpr.slice(1, closeIdx).trim();
  let pos: number = closeIdx + 1;
  while (pos < pathExpr.length && isWhitespace(pathExpr.charAt(pos))) pos++;
  const predicates: Array<string> = [];
  while (pos < pathExpr.length && pathExpr.charAt(pos) === '[') {
    pos++;
    const predStart: number = pos;
    let pDepth: number = 1;
    let pQuote: string = '';
    while (pos < pathExpr.length && pDepth > 0) {
      const ch: string = pathExpr.charAt(pos);
      if (pQuote.length > 0) {
        if (ch === pQuote) pQuote = '';
      } else if (ch === '\'' || ch === '"') {
        pQuote = ch;
      } else if (ch === '[') {
        pDepth++;
      } else if (ch === ']') {
        pDepth--;
      }
      if (pDepth > 0) pos++;
    }
    predicates.push(pathExpr.slice(predStart, pos).trim());
    if (pos < pathExpr.length && pathExpr.charAt(pos) === ']') pos++;
    while (pos < pathExpr.length && isWhitespace(pathExpr.charAt(pos))) pos++;
  }
  const current: Array<HtmlNode> = applyPredicates(queryXPathNodes(root, innerExpr), predicates);
  const tail: string = pathExpr.slice(pos).trim();
  if (tail.length === 0) return current;
  const out: Array<HtmlNode> = [];
  for (const ctx of current) {
    for (const node of evalSinglePathNodes(ctx, tail)) {
      out.push(node);
    }
  }
  return dedupeNodes(out);
}

function collectInDocumentOrder(node: HtmlNode, matched: ReadonlySet<HtmlNode>, out: Array<HtmlNode>): void {
  if (matched.has(node)) out.push(node);
  for (const child of node.children) {
    collectInDocumentOrder(child, matched, out);
  }
}

function evalSinglePathNodes(root: HtmlNode, pathExpr: string, allowVirtualRoot: boolean = true): Array<HtmlNode> {
  const parenResult: Array<HtmlNode> | undefined = evalParenthesizedPath(root, pathExpr);
  if (parenResult !== undefined) return parenResult;
  const steps: Array<XPathStep> = parseSteps(pathExpr);
  if (steps.length === 0) return [root];

  let current: Array<HtmlNode> = [root];
  for (const step of steps) {
    const next: Array<HtmlNode> = [];
    for (const ctx of current) {
      if (step.axis === 'attr') {
        const val: string | undefined = getAttr(ctx.attrs, step.nodeTest);
        if (val !== undefined) {
          const attrNodes: Array<HtmlNode> = [{
            type: 'text',
            tag: '#attr',
            attrs: {},
            children: [],
            text: val,
            parent: ctx
          }];
          const filteredAttrs: Array<HtmlNode> = applyPredicates(attrNodes, step.predicates);
          for (const item of filteredAttrs) next.push(item);
        }
        continue;
      }

      if (step.axis === 'descendant') {
        const owners: Array<HtmlNode> = [ctx];
        collectDescendants(ctx, owners, true, false, { remaining: MAX_DESCENDANT_VISITS });
        if (step.nodeTest.startsWith('@')) {
          const attrName: string = step.nodeTest.slice(1);
          const attrNodes: Array<HtmlNode> = [];
          for (const owner of owners) {
            if (owner.type !== 'element') continue;
            const val: string | undefined = getAttr(owner.attrs, attrName);
            if (val !== undefined) {
              attrNodes.push({
                type: 'text',
                tag: '#attr',
                attrs: {},
                children: [],
                text: val,
                parent: owner
              });
            }
          }
          const filteredAttrs: Array<HtmlNode> = applyPredicates(attrNodes, step.predicates);
          for (const item of filteredAttrs) next.push(item);
          continue;
        }
        const matchedSet: Set<HtmlNode> = new Set<HtmlNode>();
        let singleMatch: HtmlNode | undefined = undefined;
        let visitCount: number = 0;
        for (const owner of owners) {
          if (visitCount >= MAX_DESCENDANT_VISITS || matchedSet.size >= MAX_DESCENDANT_VISITS) break;
          visitCount += owner.children.length;
          const childGroup: Array<HtmlNode> = owner.children.filter(
            (n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest)
          );
          if (childGroup.length === 0) continue;
          const filteredGroup: Array<HtmlNode> = applyPredicates(childGroup, step.predicates);
          for (const item of filteredGroup) {
            if (!matchedSet.has(item)) {
              matchedSet.add(item);
              singleMatch = item;
              if (matchedSet.size >= MAX_DESCENDANT_VISITS) break;
            }
          }
        }
        if (matchedSet.size === 1 && singleMatch !== undefined) {
          next.push(singleMatch);
        } else if (matchedSet.size > 1) {
          collectInDocumentOrder(ctx, matchedSet, next);
        }
        continue;
      }

      let candidates: Array<HtmlNode> = [];
      if (step.axis === 'self') {
        if (step.nodeTest === '.' || matchesNodeTest(ctx, step.nodeTest)) {
          candidates = [ctx];
        }
      } else if (step.axis === 'parent') {
        if (ctx.parent !== undefined && (step.nodeTest === '..' || matchesNodeTest(ctx.parent, step.nodeTest))) {
          candidates = [ctx.parent];
        }
      } else if (step.axis === 'following-sibling') {
        if (ctx.parent !== undefined) {
          const siblings: Array<HtmlNode> = ctx.parent.children;
          const selfIdx: number = siblings.indexOf(ctx);
          if (selfIdx >= 0) {
            candidates = siblings.slice(selfIdx + 1).filter(
              (n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest)
            );
          }
        }
      } else if (step.axis === 'preceding-sibling') {
        if (ctx.parent !== undefined) {
          const siblings: Array<HtmlNode> = ctx.parent.children;
          const selfIdx: number = siblings.indexOf(ctx);
          if (selfIdx > 0) {
            candidates = siblings.slice(0, selfIdx).reverse().filter(
              (n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest)
            );
          }
        }
      } else if (step.axis === 'descendant-flat') {
        const all: Array<HtmlNode> = [];
        collectDescendants(
          ctx,
          all,
          step.nodeTest !== 'text()',
          step.nodeTest === 'text()' || step.nodeTest === 'node()',
          { remaining: MAX_DESCENDANT_VISITS }
        );
        candidates = all.filter((n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest));
      } else if (step.axis === 'descendant-or-self') {
        const all: Array<HtmlNode> = [ctx];
        collectDescendants(
          ctx,
          all,
          step.nodeTest !== 'text()',
          step.nodeTest === 'text()' || step.nodeTest === 'node()',
          { remaining: MAX_DESCENDANT_VISITS }
        );
        candidates = all.filter((n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest));
      } else {
        candidates = ctx.children.filter((n: HtmlNode): boolean => matchesNodeTest(n, step.nodeTest));
      }

      const filtered: Array<HtmlNode> = applyPredicates(candidates, step.predicates);
      if (step.axis === 'preceding-sibling') {
        filtered.reverse();
      }
      for (const item of filtered) next.push(item);
    }
    current = (step.axis === 'attr' || (step.axis === 'descendant' && step.nodeTest.startsWith('@')))
      ? next
      : dedupeNodes(next);
    if (current.length === 0) break;
  }

  if (current.length === 0 && allowVirtualRoot && root.type === 'element' && pathExpr.startsWith('/')) {
    const virtualRoot: HtmlNode = {
      type: 'document',
      tag: '#document',
      attrs: {},
      children: [root],
      text: ''
    };
    return evalSinglePathNodes(virtualRoot, pathExpr, false);
  }
  return current;
}

export function queryXPathNodes(root: HtmlNode, xpath: string): Array<HtmlNode> {
  const trimmed: string = xpath.trim();
  if (trimmed.length === 0) return [];
  const unions: Array<string> = splitTopLevel(trimmed, '|');
  if (unions.length > 1) {
    const combined: Array<HtmlNode> = [];
    for (const part of unions) {
      for (const node of evalSinglePathNodes(root, part)) {
        combined.push(node);
      }
    }
    return dedupeNodes(combined);
  }
  return evalSinglePathNodes(root, trimmed);
}

function findFirstImgAlt(node: HtmlNode): string {
  for (const child of node.children) {
    if (child.type !== 'element') continue;
    if (child.tag === 'img') {
      const alt: string | undefined = getAttr(child.attrs, 'alt');
      if (alt !== undefined) {
        const normalized: string = normalizeSpace(alt);
        if (normalized.length > 0) return normalized;
      }
    }
    const nested: string = findFirstImgAlt(child);
    if (nested.length > 0) return nested;
  }
  return '';
}

export function queryXPathString(root: HtmlNode, xpath: string): string {
  const trimmed: string = xpath.trim();
  if (trimmed.length === 0) return '';
  const nsMatch: RegExpExecArray | null = /^normalize-space\((.*)\)$/i.exec(trimmed);
  if (nsMatch !== null) {
    const inner: string = nsMatch[1].trim();
    return normalizeSpace(inner.length === 0 ? getNodeText(root) : queryXPathString(root, inner));
  }
  const strMatch: RegExpExecArray | null = /^string\((.*)\)$/i.exec(trimmed);
  if (strMatch !== null) {
    const inner: string = strMatch[1].trim();
    return inner.length === 0 ? getNodeText(root) : queryXPathString(root, inner);
  }
  const nodes: Array<HtmlNode> = queryXPathNodes(root, trimmed);
  if (nodes.length === 0) return '';
  const first: HtmlNode = nodes[0];
  if (first.type === 'text') return first.text.trim();
  const text: string = normalizeSpace(getNodeText(first));
  if (text.length > 0) return text;
  const titleAttr: string | undefined = getAttr(first.attrs, 'title');
  if (titleAttr !== undefined) {
    const normalizedTitle: string = normalizeSpace(titleAttr);
    if (normalizedTitle.length > 0) return normalizedTitle;
  }
  const altAttr: string | undefined = getAttr(first.attrs, 'alt');
  if (altAttr !== undefined) {
    const normalizedAlt: string = normalizeSpace(altAttr);
    if (normalizedAlt.length > 0) return normalizedAlt;
  }
  return findFirstImgAlt(first);
}
