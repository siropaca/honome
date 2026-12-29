// The look back at a finished stage (retro.md, from templates/retro.md). A stage is not closed
// without one, so that the next stage starts from what this one taught.

const SECTIONS = [
  '数',
  '前の段で変えると決めたこと',
  '起きたことと原因',
  '続けること',
  '次の段で変えること',
]

/**
 * Finds what is missing from a stage's look back.
 * @param {string | null} text the text of retro.md, or null when there is no file
 * @returns {string[]} the problems, empty when it is complete
 */
export function checkRetro(text) {
  if (text === null) return ['retro.md is missing (copy templates/retro.md)']
  const headings = [...text.matchAll(/^## (.+)$/gm)].map((m) => m[1].trim())
  const problems = SECTIONS.filter((s) => !headings.includes(s)).map(
    (s) => `retro.md has no section "${s}"`,
  )
  if (text.includes('TODO')) problems.push('retro.md still has TODO')
  return problems
}
