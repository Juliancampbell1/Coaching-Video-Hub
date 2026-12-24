# Clip hub

A private stockpile of saved video links, sorted for learning and use. It holds links, creator credits and notes. It never copies or re-hosts a video.

## How it works
1. **Drop**: paste many links at once. Doubles are skipped and tracking codes are removed.
2. **Sort**: tick several clips and label them together. Labeled clips wait in **Needs credit** until the creator is named.
3. **Watch**: one clip at a time, with creator, labels, takeaway, "use it for" and longer notes.
4. **Rolodex**: flip through filed clips by creator or by concept, search everything, copy a topic's notes.

Buttons are either **Learning** (needs a creator, asks for a takeaway) or **Just for me** (needs neither).

## Files
- `index.html`: the whole app, one page, no build step
- `test/flow.test.js`: walks the main flow in a browser with made-up clips. Run `node test/flow.test.js` (needs Playwright)
- `PROGRESS.md`: what is done, what is next

## Where the data lives
The app runs as a private Claude artifact and saves in that artifact's database, readable and writable only by its owner. Opened anywhere else, the page has nowhere to save and says so. No saved links or notes belong in this repo; `private/` is ignored by git.

| Collection | Fields |
|---|---|
| `clips` | `url`, `app`, `savedAt`, `concepts[]`, `creator`, `take`, `use`, `notes`, `aside`, `opened` |
| `creators` | `name`, `link`, `addedAt` |
| `concepts` | `name`, `parent`, `order`, `personal` |
