# Attached files

How an attached file reaches the model. The code is in
`Shared/Services/AttachmentReader.swift` (reading) and
`Shared/Services/DocumentExcerpt.swift` (choosing what to send). The tests are in
`Control LLMTests/AttachmentReaderTests.swift`.

## Reading

- Text is read on the device, up to 400,000 characters (about 150 pages). Each PDF page
  starts with a `[Page N]` line so answers can cite pages.
- A PDF with almost no text counts as scanned: its first 12 pages are read with on-device
  text recognition.

## Choosing what to send

The model's context is 4,096 tokens, so each question gets at most 12,000 characters of the
file (`DocumentExcerpt.budget`).

- **Short file:** sent whole.
- **A question that names pages** ("page 12", "pages 3-5", "páginas 2 y 4",
  "de la page 3 jusqu'à la page 6"): those pages first, then the start of the file, then
  passages that match any other words in the question. Lists and ranges are capped at 10 pages.
- **A summary request** ("summarize", "resumen", "résume", "tl;dr"): samples spread evenly
  from the first page to the last. Any extra topic words get up to a third of the budget.
- **Any other question:** the passages that best match its words (ranked by how rare each
  word is in the file), plus the start of the file and the passages right after the best
  matches.

The model is told whether it got the whole file, the matching parts or samples. A `[…]`
marks skipped text.

If the excerpt still has too many tokens (numbers, Chinese), the parts are chosen again from
a smaller budget, so the weakest matches drop out first, not the end of the text.

## Gotchas

- Words are lowercased, accents are removed, and words are cut to 6 letters before they are
  compared. Any word list in `DocumentExcerpt` has to use the same form; the list of
  page-request words passes itself through `prefix(6)` for this reason.
- Words come from the system's word splitter, which also splits Chinese and Japanese.
  Two-character words count only if they contain a digit ("Q3", "5G").
- The file stays attached for follow-up questions until it is removed, replaced, the model
  changes, or it is 24 hours old. Send with an empty box works only before the first
  question about the file. Voice conversations leave the file out.
- The privacy policy says the file text lives only in memory while attached. Keep that true.
