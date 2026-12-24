// Reads one release note (scripts/release/notes/<version>.html) into the parts the changelog page shows: a title, an
// opening line, and one entry per change with its short name and its explanation. The notes are written as
//   <h2>Tabbit 0.4.2: the title</h2>  <p>opening</p>  <ul> <li><strong>Short name.</strong> Explanation.</li> … </ul>  <p>closing</p>
// Nothing is reworded. A note written in another way is shown whole instead (`whole`), so no line can get lost.

export type Change = {
  /** The change in a few words (HTML). The bold words that open the line, or the whole line when it has none. */
  name: string
  /** The rest of the line (HTML), or null. */
  text: string | null
}

export type ReleaseNote = {
  title: string
  /** HTML, or null when the note starts with the list. */
  opening: string | null
  changes: Change[]
  closing: string | null
  /** The note's HTML without its heading, only when it does not have the shape above. */
  whole: string | null
}

const NOTE = /^\s*<h2>([^<]+)<\/h2>\s*(?:<p>((?:(?!<\/p>)[\s\S])*)<\/p>)?\s*<ul>([\s\S]*)<\/ul>\s*(?:<p>((?:(?!<\/p>)[\s\S])*)<\/p>)?\s*$/
const ITEM = /\s*<li>((?:(?!<\/?li>)[\s\S])*)<\/li>\s*/y

/** "Tabbit 0.4.2: suggestions you can see" → "Suggestions you can see". Other headings stay as they are. */
function shortTitle(heading: string, version: string): string {
  const prefix = `Tabbit ${version}: `
  if (!heading.startsWith(prefix)) return heading
  const rest = heading.slice(prefix.length)
  return rest[0].toUpperCase() + rest.slice(1)
}

function change(line: string): Change {
  const m = /^<strong>([\s\S]*?)<\/strong>\s*([\s\S]*)$/.exec(line.trim())
  if (!m || !m[2]) return { name: line.trim(), text: null }
  // the name stands on a line of its own, so it loses its full stop (a question mark stays)
  return { name: m[1].replace(/\.$/, ''), text: m[2] }
}

export function parseReleaseNote(html: string, version: string): ReleaseNote {
  const heading = /<h2>([\s\S]*?)<\/h2>/.exec(html)?.[1].trim() ?? `Tabbit ${version}`
  const note = NOTE.exec(html)
  const changes: Change[] = []
  let read = 0
  if (note) {
    ITEM.lastIndex = 0
    for (let m = ITEM.exec(note[3]); m; m = ITEM.exec(note[3])) {
      changes.push(change(m[1]))
      read = ITEM.lastIndex
    }
  }
  const title = shortTitle(heading, version)
  if (!note || !changes.length || read !== note[3].length) {
    return { title, opening: null, changes: [], closing: null, whole: html.replace(/<h2>[\s\S]*?<\/h2>\s*/, '').trim() }
  }
  return { title, opening: note[2]?.trim() ?? null, changes, closing: note[4]?.trim() ?? null, whole: null }
}
