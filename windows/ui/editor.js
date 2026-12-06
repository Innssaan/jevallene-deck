// Arranging keys on the PC. The deck is the same JSON the phone stores; edits are saved at once.
(() => {
  const core = DeckCore;
  const colors = [0xff2a2d33, 0xff1f4e8c, 0xff1e6b4f, 0xff8c3b1f, 0xff6b2a6e, 0xff8c1f33];
  const css = (argb) => `#${(argb & 0xffffff).toString(16).padStart(6, "0")}`;
  const ui = (id) => document.getElementById(id);

  let data; // {deck, rev, apps, sounds}
  let profileId, pageId;
  let selected = null; // slot
  let dragFrom = null;

  const library = () => data.deck;
  const profile = () => core.profiles(library()).find((p) => p.id === profileId) ?? core.profiles(library())[0];
  const deck = () => profile().deck;
  const page = () => deck().pages.find((p) => p.id === pageId && core.isGrid(p)) ?? deck().pages.find(core.isGrid);

  async function load() {
    data = await invoke("get_deck");
    if (data.deck) {
      profileId ??= data.deck.active;
    }
    render();
  }

  // Called by main.js with the revision the PC reports.
  window.syncDeck = (rev) => {
    if (!data || data.rev !== rev) load().catch(fail);
  };

  async function save() {
    try {
      data.rev = await invoke("save_deck", { deck: data.deck, rev: data.rev });
    } catch (e) {
      fail(e);
      await load();
      return;
    }
    render();
  }

  function caption(button) {
    if (button.action === "key" || button.action === "key.hold") return button.args.keys ?? "";
    if (button.action === "launch") return "buka";
    if (button.action === "app.close") return "tutup";
    return button.action;
  }

  function render() {
    const ready = Boolean(data.deck);
    ui("editor-empty").hidden = ready;
    ui("editor-body").hidden = !ready;
    if (!ready) return;
    const all = core.profiles(library());
    ui("editor-profile").replaceChildren(...all.map((p) => new Option(p.name, p.id)));
    ui("editor-profile").value = profile().id;
    ui("editor-profile").hidden = all.length < 2;
    const current = page();
    if (!current) {
      ui("editor-grid").replaceChildren();
      ui("editor-tabs").replaceChildren();
      return;
    }
    pageId = current.id;
    ui("editor-tabs").replaceChildren(
      ...deck().pages.filter(core.isGrid).map((p) => {
        const tab = element("button", { type: "button", textContent: p.parent ? `↳ ${p.name}` : p.name });
        if (p.id === current.id) tab.className = "on";
        tab.onclick = () => {
          pageId = p.id;
          selected = null;
          render();
        };
        return tab;
      }),
    );
    const [columns, rows] = core.layouts[deck().layout] ?? core.layouts["5x3"];
    const last = current.buttons.reduce((m, b) => Math.max(m, b.slot), 0);
    const count = columns * Math.max(rows, Math.floor(last / columns) + 1);
    ui("editor-grid").style.gridTemplateColumns = `repeat(${columns}, minmax(0, 96px))`;
    ui("editor-grid").replaceChildren(...Array.from({ length: count }, (_, slot) => cell(current, slot)));
    renderForm(current);
  }

  function cell(current, slot) {
    const button = core.at(current, slot);
    const back = current.parent && slot === 0;
    const key = element("button", { type: "button", className: "key" });
    key.dataset.slot = slot;
    if (selected === slot) key.classList.add("on");
    if (back) {
      key.textContent = "Kembali";
      key.disabled = true;
      return key;
    }
    if (!button) {
      key.textContent = "+";
      key.classList.add("empty");
      key.ariaLabel = `Slot kosong ${slot + 1}`;
    } else {
      key.style.background = css(button.color);
      const app = data.apps.find((a) => a.id === button.args.appId);
      const picture = button.icon?.startsWith("img:") ? `data:image/png;base64,${button.icon.slice(4)}` : !button.icon && app?.icon;
      if (picture) key.append(element("img", { src: picture, alt: "", draggable: false }));
      key.append(element("span", { textContent: button.label }));
      if (!picture) key.append(element("small", { textContent: caption(button) }));
    }
    key.onpointerdown = () => (dragFrom = button ? slot : null);
    key.onclick = () => {
      selected = slot;
      render();
    };
    return key;
  }

  // Pointer events, not HTML5 drag and drop: Tauri takes that over for dropped files on Windows.
  document.addEventListener("pointerup", (event) => {
    const from = dragFrom;
    dragFrom = null;
    const target = event.target.closest?.("#editor-grid .key");
    if (from === null || !target) return;
    const to = Number(target.dataset.slot);
    if (core.move(page(), from, to)) {
      selected = to;
      save();
    }
  });

  function renderForm(current) {
    const button = selected === null ? null : core.at(current, selected);
    ui("editor-edit").hidden = !button;
    ui("editor-new").hidden = selected === null || Boolean(button);
    if (button) {
      ui("edit-label").value = button.label;
      ui("edit-colors").replaceChildren(
        ...colors.map((color, i) => {
          const swatch = element("button", { type: "button", className: "swatch", ariaLabel: `Warna ${i + 1}` });
          swatch.style.background = css(color);
          if (button.color === color) swatch.classList.add("on");
          swatch.onclick = () => {
            button.color = color;
            save();
          };
          return swatch;
        }),
      );
    } else {
      fillTarget();
    }
  }

  function fillTarget() {
    const kind = ui("new-kind").value;
    const list = kind === "launch" || kind === "app.close" ? data.apps : kind === "sound.play" ? data.sounds : null;
    ui("new-target").hidden = !list;
    ui("new-keys").hidden = Boolean(list);
    ui("new-keys").placeholder = kind === "text.type" ? "Teks yang diketik" : "contoh: ctrl+shift+s";
    if (list) ui("new-target").replaceChildren(...list.map((item) => new Option(item.name, item.id)));
  }

  ui("new-kind").onchange = fillTarget;
  ui("editor-profile").onchange = () => {
    profileId = ui("editor-profile").value;
    pageId = selected = null;
    render();
  };

  ui("editor-new").onsubmit = (event) => {
    event.preventDefault();
    const kind = ui("new-kind").value;
    const target = ui("new-target").selectedOptions[0];
    const typed = ui("new-keys").value;
    let args;
    if (kind === "key") args = { keys: typed.trim() };
    else if (kind === "text.type") args = { text: typed };
    else if (kind === "sound.play") args = { id: target?.value, mode: "toggle" };
    else args = { appId: target?.value };
    if (Object.values(args).some((v) => !v)) return fail("Isi dulu sasarannya.");
    const label = ui("new-label").value.trim() || target?.text || typed.trim().slice(0, 20);
    page().buttons.push({ label, action: kind, args, color: colors[0], icon: "", slot: selected });
    event.target.reset();
    fillTarget();
    save();
  };

  ui("editor-edit").onsubmit = (event) => {
    event.preventDefault();
    const button = core.at(page(), selected);
    const label = ui("edit-label").value.trim();
    if (!button || !label) return;
    button.label = label;
    // A folder's page carries the same name as its key.
    if (button.action === "folder") {
      const folder = deck().pages.find((p) => p.id === button.args.page);
      if (folder) folder.name = label;
    }
    save();
  };

  ui("edit-remove").onclick = () => {
    const button = core.at(page(), selected);
    const extra = button.action === "folder" ? " beserta isi foldernya" : "";
    if (!confirm(`Hapus tombol "${button.label}"${extra}?`)) return;
    core.remove(deck(), page(), button);
    save();
  };

  ui("page-export").onclick = () => {
    const current = page();
    invoke("export_page", { name: current.name, page: core.exportPage(current) }).catch(fail);
  };

  ui("page-import").onclick = async () => {
    try {
      const file = await invoke("import_page");
      if (!file) return;
      // A key can type text and press shortcuts on this PC, so a stranger's file is a risk.
      if (!confirm(`Impor halaman "${file.name}" berisi ${file.buttons?.length ?? 0} tombol? Tombol bisa mengetik dan menekan shortcut di PC ini, jadi impor hanya file dari orang yang kamu percaya.`)) return;
      pageId = core.importPage(deck(), file, `p${Date.now()}`).id;
      selected = null;
      await save();
    } catch (e) {
      fail(e.message ?? e);
    }
  };
})();