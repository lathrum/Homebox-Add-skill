---
name: homebox-add
description: Add an item to a self-hosted Homebox inventory from an attached receipt, photo, or product URL. Use when the user wants to add, enter, log, or catalog something in Homebox, or invokes /homebox-add. Handles duplicate checking, field extraction, product photo sourcing, receipt attachment, and verification.
argument-hint: "[product URL or file path or description] (optional if a receipt/photo is attached)"
---

# Add an item to Homebox

Self-contained operational procedure for adding items to a Homebox
instance through its API. See the Connection section for setup.

## Inputs

The user will supply some mix of:

- an attached **receipt** (PDF or image) — read it for model, price, date, vendor, serial
- an attached **photo** of the item, its box label, or its device plate
- a **product URL** (retailer or manufacturer page)
- a plain description

Any of these alone is enough to proceed. Never block waiting for the rest.

**How the input arrives.** Anything typed after `/homebox-add` is available as
`$ARGUMENTS` (and `$0`, `$1`, ... positionally). A file attached in the same
message is surfaced as a real path on disk, usually under the user's Downloads
folder, and is normally already read into the conversation. If for any reason
the attachment content is not present, locate it and read it:

```bash
ls -t ~/Downloads/*.pdf ~/Downloads/*.jpg ~/Downloads/*.png 2>/dev/null | head -5
```

Then confirm the file you picked matches what the user described before using it.
Never assume the newest file is the right one without checking its contents.

**A local capture pipeline.** If a `LOCAL.md` sits beside this file, read it
first: it describes where files arrive from (a phone sync folder, a scanner
drop), and what cleanup is expected after ingest. Without it, attachments and
`~/Downloads` are the only sources.

**One item per invocation.** Before creating anything, list whatever inbox is in
play, read every file, and state the grouping you intend: which files belong to
the item you are adding, and which are something else you will leave for a later
run. Confirm it with the user, then proceed with one item only.

Group by **what the images show** first — that is the strong signal, and you have
already read them. Camera filenames usually carry a capture timestamp
(`IMG_20260731_142653.jpg`); use it to corroborate. Do not trust file mtimes,
which sync clients rewrite in transit. Several shots of the same item (item, box
label, device label, receipt) are one record, not several.

**After step 7 verification passes, clean up the inbox as `LOCAL.md` directs.**
Homebox now holds the files as attachments. Order matters: verify first, clean up
second — never delete a file whose upload you have not confirmed. That is still
only a weak guard against adding the same item twice; the step 2 dedupe check is
the real backstop, and it cannot distinguish two identical units.

## Procedure

### 1. Extract what you can

Read every attachment with the Read tool. PDFs and images both render. Pull:
model number, serial, price actually paid, order date, vendor, order number,
UPC, and variant details (size, colour, capacity).

If a product URL is given, fetch it for the model number and specs. If no
product URL is given, search the web for the extracted model number to confirm
the make, official product name, and specs, and to fill `description` and
`notes`.

### 2. Check for a duplicate before creating anything

```bash
KEY=$(cat ~/.claude/homebox.key)
curl -s -H "Authorization: Bearer $KEY" --get \
  --data-urlencode "q=<single-token>" "$HOMEBOX_URL/entities"
```

**`q=` is a contiguous substring match, not a word search.** A multi-word phrase
matches only if those exact words sit adjacent in that order. Against an item
named `Acme AC-9000 Whisper 2 AX6000 Wi-Fi 6 Router`, each of `AC-9000`, `Acme`,
`AX6000` and `Whisper 2` returns it, while `Acme router` and `wireless router`
return **nothing** — both are words that appear in the item but are not adjacent.

So run **several single-token searches**, not one phrase: the model number first,
then the manufacturer, then a distinctive word from the product name. A phrase
copied off a label is the classic miss — a label reading "AX6000 Wireless Router"
finds nothing against an item named "Wi-Fi 6 Router". Treat a single zero-result
search as meaningless.

If a plausible match exists, **stop and tell the user what you found, with its
asset ID.** Offer all three options, not two:

1. **Attach to the existing item** — the usual intent when the new input is a
   photo of something already inventoried. Use `attach(eid, ...)` against the
   existing entity; do not create anything. `by_asset("000-009")` gets the id.
2. **Update the existing item** — new information about the same unit, e.g. a
   serial read off a label after the fact.
3. **Add a second unit** — genuinely a second physical object.

Do not silently create a duplicate. A bare photo of an installed device often
shows no model number at all, which makes the search a guess; when you are not
confident, ask rather than assume it is new.

### 3. Pick a location

Use the existing location tree; list it and ask the user where the item lives.
Do not invent a new location for one item.

```bash
curl -s -H "Authorization: Bearer $KEY" "$HOMEBOX_URL/entities/tree"
```

Or from Python, `locations()` returns `[(name, id), ...]` and
`location_by_name("Office")` resolves one directly. Note that `GET /entities`
returns **items only** and has no entity-type filter — the tree is the only way
to enumerate locations, and it is what to use on an inventory with no items yet.
`location_id(asset_id)` reads a location off an existing neighbour, which only
works once something is already stored there.

### 4. Decide which images become attachments

**A real photo of the user's own item always wins.** If one exists, it is the
primary photo and you skip the render lookup entirely — do not source a stock
image to sit alongside it. The user's photo proves ownership and shows actual
condition, which matters for an insurance claim; a render proves nothing and can
misrepresent a scratched unit as pristine. It also sidesteps the wrong-variant
problem below.

Only when there is no photo of the actual item, find an official product render.
Manufacturer CDNs are most reliable; some retailers return 403 to automated
fetches. For anything non-trivial, dispatch a subagent to find and verify it.

**View the image with the Read tool before uploading.** Confirm it is the right
product, variant, and colour. Wrong-variant stock photos are a recurring problem.

**Do not attach a label that carries credentials.** Network gear routinely prints
a default Wi-Fi passphrase or admin password on the underside, often alongside a
QR code encoding the same secret — redacting the printed text is not enough, and
decoding the QR is the only way to know what it holds. Read such a label for
`serialNumber`, MAC, and model, write those into fields, then leave the file
unattached and say so. The label is an input; the fields are the record.

Box labels are usually safe — marketing and compliance data, rarely credentials —
but they often lack the serial, so both labels may be needed.

### 5. Create, then fill

`POST /entities` accepts only `name`, `entityTypeId`, `parentId`, `quantity`.
Everything else needs a follow-up PUT. The asset ID is assigned automatically —
never choose one.

Use `homebox.py`, the sibling file next to this SKILL.md. It encodes every known
API gotcha:

```python
import sys, os
sys.path.insert(0, os.path.expanduser("~/.claude/skills/homebox-add"))
from homebox import get, search, by_asset, create, update, attach, verify, \
                    locations, location_by_name, location_id, item_type_id
```

`homebox.py` must stay in the same folder as this SKILL.md.

### 6. Attach receipt and photos

Receipt as `type=receipt`. Photos as `type=photo`, with exactly one carrying
`primary=true` — the user's own photo of the item if there is one, otherwise the
render (see step 4). Additional photos attach as non-primary; there is no cap.

Give every attachment a title saying what it shows (`Box label - model, FCC ID`),
so a record with four files is still readable a year later.

### 7. Verify, then report

Re-read the item and confirm: the fields hold the intended values, `assetId` is
unchanged, the `name` is byte-identical to what you wrote, and every attachment
is present with the right type, title, and primary flag. Report the result
plainly; if something failed, say so with the output.

Say explicitly which files you attached, which you deliberately did not, and
which inbox files you left for a later run.

## Field rules

Consistent conventions keep the database searchable; match these exactly.

| Field | Rule |
|---|---|
| `name` | `<Make> <Model> <short description>`, e.g. `DeWalt DCE512B 8-in Jobsite Fan`. Include the variant when the model alone is ambiguous. |
| `manufacturer` | The actual maker. Not the retailer, not the Amazon seller, not the firmware. |
| `modelNumber` | Manufacturer model or retail SKU. Prefer the number on the device or box over a marketing name (`EA9300`, not `AC4000`). |
| `serialNumber` | Only from a device label, box label, or receipt. **Never guess.** Leave blank if unknown and note in `notes` that it is pending. A blank is honest; a wrong serial is worse than nothing. |
| `purchasePrice` | What was **actually paid**, after discounts and coupons. Not list price, not the total with tax. |
| `purchaseDate` | The **order date**. Not the ship or delivery date. |
| `purchaseFrom` | The retailer. |
| `warrantyExpires` | **Derive it; do not leave it blank** just because no receipt prints an expiry date. Add the term to `purchaseDate`. Where a vendor warranty and an extended plan overlap, record the **longer** one — it is the date that answers "am I still covered". |
| `warrantyDetails` | Every coverage in full, each with its own explicit expiry date, so the single `warrantyExpires` value cannot mislead. Say which coverage it was taken from. |
| `description` | What it is, in a sentence. Include what is and is not in the box (bare tool, no battery). |
| `notes` | Everything the fields cannot hold: order number, list price, discount, total billed with tax, UPC, useful specs, and any pending-serial note. |

**Multi-item orders:** give each item its own line price. Never fold an
accessory's cost into the main item. Attach the same receipt to each and note
what else was on the order.

**Warranties:** an extended plan on the receipt is a service contract, not a
second physical object — put it in `warrantyDetails` with its price in `notes`,
do not inventory it separately. Check whether its term runs from the purchase
date or only starts once the vendor warranty lapses; that moves the expiry by
the length of the vendor term, and receipts rarely say which. State the
assumption you used. A lifetime warranty sets `lifetimeWarranty: true` and
leaves `warrantyExpires` blank.

**Items no longer owned:** fill `soldDate`, `soldTo`, `soldPrice`, `soldNotes`,
then set `archived: true`. Never delete.

## API gotchas

1. **PUT silently clears `assetId`** if omitted. Always include it; assert it survived.
2. **Decode responses as UTF-8 explicitly.** `subprocess.run(..., text=True)` on
   Windows uses cp1252 and double-encodes non-ASCII on write-back (`°` → `Â°`).
   Capture bytes, call `.decode("utf-8")`.
3. **Verify names, not just changed fields** — the encoding bug is otherwise invisible.
4. **Empty dates return `0001-01-01...`.** Treat any `0001` prefix as empty.
5. **`POST /entities` accepts only four fields.** Everything else is a follow-up PUT.
6. **Archived items are excluded from `GET /entities`.** Use `?includeArchived=true`
   before concluding something was deleted.
7. **Never overwrite a populated field** without putting the old value in `notes`
   with a reason.
8. **No `/` in an attachment title.** Homebox treats the title as a path and keeps
   only the basename, silently: `"Device label - S/N, MAC"` is stored as `"N, MAC"`.
   Write `S-N` or `and` instead. Fix an existing one with
   `PUT /entities/{id}/attachments/{attachment_id}` — `{"title": ..., "type": ...}`.
9. **PUT is a full replace: anything omitted is deleted, not left alone.** `assetId`
   (gotcha 1) is one instance of a general rule. `update()` rebuilds the body from
   `KEEP`, so a field missing from that list survives the write that sets it and is
   then blanked by the *next* update to the item. `KEEP` covers every scalar
   `repo.EntityUpdate` accepts in `/swagger/doc.json`; re-diff it if your Homebox
   version differs. Two fields cannot round-trip by name and are handled explicitly
   in `update()` — GET returns `tags` as objects while PUT wants `tagIds`, and custom
   `fields` has no `KEEP` entry at all. Both are wiped by omission, along with
   `syncChildEntityLocations`. `entityTypeId` is the one omission the server
   tolerates. When adding a field, extend `KEEP` and check the GET name matches the
   PUT name.

## Connection

- Base: set `HOMEBOX_URL`, or create a `homebox_local.py` beside `homebox.py`
  with `BASE = "https://homebox.example.com/api/v1"`. Both are gitignored, so
  your instance URL never enters the repo and a fork stays safe to push. Falls
  back to the `http://192.168.1.100:3100/api/v1` placeholder.
- The shell snippets below use `$HOMEBOX_URL`; export it first, or substitute
  your own base.
- Auth: `Authorization: Bearer $(cat ~/.claude/homebox.key)`
- Never paste the key into a script, note, commit, or chat message.
- `setup-key.sh` beside this file mints a key and writes it to
  `~/.claude/homebox.key` with mode 600, prompting for credentials so they
  never reach argv or the transcript.
- On 401, the key is wrong or expired: generate a new one in the Homebox web UI
  and update `~/.claude/homebox.key`.

Homebox v0.26 renamed `/items` to `/entities`. Any `/api/v1/items` reference is
stale and will 404. On older versions, substitute `/items` for `/entities`.
