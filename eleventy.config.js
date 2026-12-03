// Eleventy settings for the public site. Output goes to public/, which also
// holds data that Eleventy must never own (public/api/, public/.well-known/,
// public/status/, robots.txt, llms.txt), so no clean-up and no passthrough
// copy is configured here.
export default function () {
  return {
    dir: {
      input: "site",
      output: "public",
      includes: "_includes",
      layouts: "_layouts",
      data: "_data",
    },
    templateFormats: ["njk", "md"],
  };
}
