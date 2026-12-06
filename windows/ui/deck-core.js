// The deck rules the PC editor shares with the phone (android/lib/deck.dart). No DOM here.
const DeckCore = (() => {
  // name: [columns, rows]
  const layouts = { "3x2": [3, 2], "5x3": [5, 3], "8x4": [8, 4] };

  // The stored value is a library of profiles, or a bare deck from an early build.
  const profiles = (library) => library.profiles ?? [{ id: "default", name: "Utama", deck: library }];
  const isGrid = (page) => (page.kind ?? "grid") === "grid";
  const at = (page, slot) => page.buttons.find((b) => b.slot === slot);

  // Slot 0 of a folder belongs to its back key.
  function firstFree(page) {
    let slot = page.parent ? 1 : 0;
    while (at(page, slot)) slot++;
    return slot;
  }

  // Dropping onto an occupied slot swaps the two buttons.
  function move(page, from, to) {
    const button = at(page, from);
    if (!button || from === to || (page.parent && to === 0)) return false;
    const other = at(page, to);
    if (other) other.slot = from;
    button.slot = to;
    return true;
  }

  // Removing the last button that opens a folder removes the folder and what is in it.
  function remove(deck, page, button) {
    page.buttons.splice(page.buttons.indexOf(button), 1);
    if (button.action !== "folder") return;
    const target = button.args.page;
    if (deck.pages.some((p) => p.buttons.some((b) => b.args.page === target))) return;
    const folder = deck.pages.find((p) => p.id === target && p.parent);
    if (!folder) return;
    for (const child of [...folder.buttons]) remove(deck, folder, child);
    deck.pages.splice(deck.pages.indexOf(folder), 1);
  }

  // Keys that point at other pages or profiles mean nothing in another deck.
  const local = new Set(["folder", "page", "profile"]);
  function exportPage(page) {
    return { jevallenePage: 1, name: page.name, buttons: page.buttons.filter((b) => !local.has(b.action)) };
  }

  const isObject = (v) => v !== null && typeof v === "object" && !Array.isArray(v);

  // A page file comes from outside: anything the phone could choke on is refused.
  function importPage(deck, data, id) {
    const bad = () => new Error("Bukan file halaman yang sah.");
    if (!isObject(data) || data.jevallenePage !== 1 || typeof data.name !== "string" || !Array.isArray(data.buttons)) throw bad();
    const used = new Set();
    const buttons = data.buttons.map((b) => {
      if (!isObject(b) || typeof b.label !== "string" || typeof b.action !== "string" || !isObject(b.args) || !Number.isInteger(b.color)) throw bad();
      if (local.has(b.action)) throw bad();
      let slot = Number.isInteger(b.slot) && b.slot >= 0 && b.slot < 200 ? b.slot : 0;
      while (used.has(slot)) slot++;
      used.add(slot);
      const clean = { label: b.label, action: b.action, args: b.args, color: b.color, icon: typeof b.icon === "string" ? b.icon : "", slot };
      if (isObject(b.alt)) clean.alt = b.alt;
      return clean;
    });
    const page = { id, name: data.name, buttons };
    deck.pages.push(page);
    return page;
  }

  return { layouts, profiles, isGrid, at, firstFree, move, remove, exportPage, importPage };
})();
if (typeof module !== "undefined") module.exports = DeckCore;