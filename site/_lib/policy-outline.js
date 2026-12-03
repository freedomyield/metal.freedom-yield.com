// Section numbers for the headings outside the articles of a policy page.
// "条" / "Article" belong only to articles written in the body, never to these labels.

const FIRST_SECTION_NUMBER = 1;
const ALREADY_NUMBERED = /^\s*(\d+\s*[.)．]|第\s*\d+\s*条|Article\s+\d+)/i;

function assertHeading(heading) {
  if (!heading || typeof heading.id !== "string" || heading.id === "") {
    throw new Error("policy outline: every heading needs a non-empty id");
  }
  if (typeof heading.title !== "string" || heading.title === "") {
    throw new Error("policy outline: every heading needs a non-empty title");
  }
}

export function buildPolicyOutline(headings) {
  if (!Array.isArray(headings)) {
    throw new Error("policy outline: headings must be an array");
  }
  let sectionNumber = FIRST_SECTION_NUMBER;
  return headings.map((heading) => {
    assertHeading(heading);
    const { id, title } = heading;
    if (ALREADY_NUMBERED.test(title)) {
      return { id, sectionLabel: null, title };
    }
    return { id, sectionLabel: `${sectionNumber++}.`, title };
  });
}
