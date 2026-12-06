// node ui-test/deck-core.test.js
const assert = require("node:assert");
const core = require("../ui/deck-core.js");

const key = (label, slot, action = "key", args = { keys: "a" }) => ({ label, action, args, color: 1, icon: "", slot });
const folder = { id: "f", name: "F", parent: "home", buttons: [key("in", 1)] };
const home = { id: "home", name: "Utama", buttons: [key("a", 0), key("b", 1), key("dir", 2, "folder", { page: "f" })] };
const deck = { pages: [home, folder] };

assert.ok(core.move(home, 0, 1));
assert.deepStrictEqual([core.at(home, 0).label, core.at(home, 1).label], ["b", "a"]);
assert.ok(core.move(home, 0, 7));
assert.strictEqual(core.firstFree(home), 0);
assert.ok(!core.move(folder, 1, 0), "the back key's slot stays free");

const file = core.exportPage(home);
assert.deepStrictEqual(file.buttons.map((b) => b.label).sort(), ["a", "b"], "folder keys stay behind");
const copy = core.importPage(deck, JSON.parse(JSON.stringify(file)), "p1");
assert.strictEqual(deck.pages.at(-1), copy);
for (const bad of [null, {}, { jevallenePage: 1, name: "x", buttons: [{ label: 1 }] }, { ...file, buttons: [key("d", 0, "folder", { page: "f" })] }]) {
  assert.throws(() => core.importPage(deck, bad, "p2"));
}
assert.strictEqual(deck.pages.length, 3);

core.remove(deck, home, core.at(home, 2));
assert.ok(!deck.pages.some((p) => p.id === "f"), "the folder goes with its key");
assert.strictEqual(core.profiles(deck)[0].deck, deck);
console.log("deck-core ok");