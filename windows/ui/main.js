const { invoke } = window.__TAURI__.core;
const $ = (id) => document.getElementById(id);
const fail = (e) => ($("error").textContent = String(e));

// Device names come from phones, so everything is set with textContent.
function list(target, items, empty, label, detail, action, onClick) {
  target.replaceChildren(
    ...(items.length ? items : [null]).map((item) => {
      const li = document.createElement("li");
      if (!item) {
        li.textContent = empty;
        return li;
      }
      const text = document.createElement("div");
      const small = document.createElement("small");
      text.textContent = label(item);
      small.textContent = detail(item);
      text.append(document.createElement("br"), small);
      const button = document.createElement("button");
      button.textContent = action;
      button.onclick = () => onClick(item).then(refresh, fail);
      li.append(text, button);
      return li;
    }),
  );
}

function element(tag, properties) {
  return Object.assign(document.createElement(tag), properties);
}

function permissions(all, device) {
  const box = element("div", {});
  const names = { input: "Keyboard/mouse", launch: "Aplikasi", audio: "Audio", sound: "Soundboard", obs: "OBS", media: "Media", deck: "Ubah deck", power: "Daya (kunci/matikan)" };
  for (const permission of all) {
    const check = element("input", { type: "checkbox", checked: !device.denied.includes(permission) });
    check.onchange = () => invoke("set_permission", { id: device.id, permission, allowed: check.checked }).then(refresh, fail);
    const label = element("label", {});
    label.append(check, ` ${names[permission] ?? permission} `);
    box.append(label);
  }
  return box;
}

let soundState = { sounds: [], outputs: [] };

// One choice for the whole board, so a new cable does not mean editing every sound by hand.
$("sounds-all").onclick = async () => {
  try {
    const device = $("sounds-all-device").value || null;
    const monitor = $("sounds-all-monitor").checked;
    for (const s of soundState.sounds) await invoke("update_sound", { id: s.id, volume: s.volume, device, monitor });
    refresh();
  } catch (e) {
    fail(e);
  }
};

function renderSounds(state) {
  soundState = state;
  const all = $("sounds-all-device");
  const chosen = all.value;
  all.replaceChildren(new Option("Perangkat bawaan", ""), ...state.outputs.map((o) => new Option(o, o)));
  all.value = state.outputs.includes(chosen) ? chosen : "";
  $("sounds").replaceChildren(
    ...state.sounds.map((sound) => {
      const li = element("li", {});
      const name = element("div", { textContent: sound.name, title: sound.path });
      const volume = element("input", { type: "range", min: 0, max: 100, value: sound.volume, ariaLabel: "Volume" });
      const device = element("select", { ariaLabel: "Keluaran" });
      device.append(new Option("Perangkat bawaan", ""), ...state.outputs.map((o) => new Option(o, o)));
      if (sound.device && !state.outputs.includes(sound.device)) device.append(new Option(`${sound.device} (tidak ada)`, sound.device));
      device.value = sound.device ?? "";
      const monitor = element("input", { type: "checkbox", checked: sound.monitor });
      const monitorLabel = element("label", {});
      monitorLabel.append(monitor, " Monitor");
      const save = () =>
        invoke("update_sound", { id: sound.id, volume: Number(volume.value), device: device.value || null, monitor: monitor.checked })
          .then(refresh, fail);
      volume.onchange = device.onchange = monitor.onchange = save;
      const test = element("button", { textContent: "Tes", title: "Putar di PC; tekan lagi untuk berhenti" });
      test.onclick = () => invoke("test_sound", { id: sound.id }).catch(fail);
      const remove = element("button", { textContent: "Hapus" });
      remove.onclick = () => invoke("remove_sound", { id: sound.id }).then(refresh, fail);
      li.append(name, volume, device, monitorLabel, test, remove);
      return li;
    }),
  );
}

// Each form calls one command, then reloads.
function submit(id, run) {
  $(id).onsubmit = async (event) => {
    event.preventDefault();
    $("error").textContent = "";
    try {
      await run(event.target);
      await refresh();
    } catch (e) {
      fail(e);
    }
  };
}

submit("add-sound", async (form) => {
  await invoke("add_sound", { name: $("sound-name").value, path: $("sound-path").value });
  form.reset();
});
submit("options", () => invoke("set_options", { streams: Number($("streams").value), auditDays: Number($("audit-days").value) }));
submit("obs", async () => {
  await invoke("set_obs", { port: Number($("obs-port").value), password: $("obs-password").value });
  $("obs-password").value = "";
});
submit("discord", async () => {
  await invoke("set_discord", { clientId: $("discord-id").value, secret: $("discord-secret").value });
  $("discord-secret").value = "";
});
$("discord-link").onclick = async () => {
  $("discord-state").textContent = "Menunggu Authorize di Discord…";
  await invoke("link_discord").then(refresh, (e) => {
    fail(e);
    return refresh();
  });
};
submit("restore", async () => {
  if (!confirm("Deck, daftar aplikasi, dan daftar suara saat ini akan diganti. Lanjutkan?")) return;
  const skipped = await invoke("import_backup", { path: $("restore-path").value });
  $("backup-result").textContent = skipped ? `Dipulihkan. ${skipped} entri dilewati karena filenya tidak ada.` : "Dipulihkan.";
});
$("backup").onclick = () => invoke("export_backup").then((path) => ($("backup-result").textContent = `Tersimpan di ${path}`), fail);
$("log-details").ontoggle = async () => {
  if (!$("log-details").open) return;
  const entries = await invoke("audit_log").catch(fail);
  $("log").replaceChildren(...(entries ?? []).map((e) => element("li", { textContent: `${e.at} UTC · ${e.device} · ${e.event}` })));
};

let shown;
async function refresh() {
  const state = await invoke("overview");
  window.syncDeck?.(state.deckRev);
  const snapshot = JSON.stringify(state);
  if (snapshot === shown) return; // re-rendering would drop keyboard focus
  shown = snapshot;
  if (state.error) fail(state.error);
  $("port").textContent = state.port;
  $("fp").textContent = state.fingerprint.toUpperCase().match(/../g).join(":");
  const host = $("host");
  if (host.options.length !== state.addresses.length) {
    host.replaceChildren(...state.addresses.map((a) => new Option(a, a)));
  }
  $("pair").disabled = !state.addresses.length;
  list($("devices"), state.devices, "Belum ada.", (d) => d.name || "(tanpa nama)", (d) => (d.online ? "● Tersambung sekarang" : `Terakhir tersambung ${d.last_seen} UTC`),
    "Cabut", (d) => invoke("revoke", { id: d.id }));
  state.devices.forEach((device, i) => $("devices").children[i].firstChild.append(permissions(state.permissions, device)));
  renderSounds(state);
  $("autostart").checked = state.autostart;
  $("phone-audio").checked = state.phoneAudio;
  const [pin, pout, hin, hout] = state.phoneAudioDevices;
  // A saved name is a fragment ("Thronmax"), so it picks the full device name that contains it.
  const fill = (id, names, saved, auto) => {
    const select = $(id);
    select.replaceChildren(...(auto ? [new Option(auto, "")] : []), ...names.map((n) => new Option(n, n)));
    select.value = names.find((n) => saved && n.includes(saved)) ?? "";
  };
  fill("phone-in", state.inputs, pin, "Tidak diubah");
  fill("phone-out", state.outputs, pout, "Tidak diubah");
  fill("home-in", state.inputs, hin, "Otomatis (seperti sebelum HP tersambung)");
  fill("home-out", state.outputs, hout, "Otomatis (seperti sebelum HP tersambung)");
  if (state.dropped) $("dropped").textContent = state.dropped;
  const cable = state.outputs.find((name) => /cable input/i.test(name));
  $("cable").textContent = cable ? `Terdeteksi: ${cable}. Lanjutkan dari langkah 2.` : "Kabel virtual belum terdeteksi.";
  $("streams").value = state.streams;
  $("audit-days").value = state.auditDays;
  $("obs-port").value = state.obsPort;
  $("obs-password").placeholder = state.obsPasswordSet ? "tersimpan (kosongkan bila tidak diubah)" : "password WebSocket OBS";
  $("discord-id").value = state.discordId;
  $("discord-secret").placeholder = state.discordSecretSet ? "tersimpan (kosongkan bila tidak diubah)" : "Client Secret";
  $("discord-state").textContent = state.discordLinked ? "Terhubung ke Discord." : "Belum terhubung.";
  $("discord-last").textContent = state.discordLast ? `Aksi terakhir: ${state.discordLast}` : "";
  list($("apps"), state.apps, "Belum ada.", (a) => a.name, (a) => a.path, "Hapus", (a) => invoke("remove_app", { id: a.id }));
}

let hideTimer;
$("pair").onclick = async () => {
  const offer = await invoke("pair_offer", { host: $("host").value }).catch(fail);
  if (!offer) return;
  $("qr").innerHTML = offer.svg; // generated by our own backend
  $("pin").textContent = offer.pin;
  $("offer").hidden = false;
  clearTimeout(hideTimer);
  hideTimer = setTimeout(() => ($("offer").hidden = true), 120000);
};

$("add").onsubmit = async (event) => {
  event.preventDefault();
  $("error").textContent = "";
  try {
    await invoke("add_app", { name: $("name").value, path: $("path").value });
    event.target.reset();
    await refresh();
  } catch (e) {
    fail(e);
  }
};

// Picking a shortcut only fills the form; "Tambah" still decides what the phone may open.
invoke("desktop_shortcuts").then((found) => $("desktop").append(...found.map(([name, path]) => new Option(name, path))), fail);
$("desktop").onchange = () => {
  const picked = $("desktop").selectedOptions[0];
  if (!picked.value) return;
  $("name").value = picked.text;
  $("path").value = picked.value;
  $("desktop").value = "";
};

// "Pilih …" buttons: sounds are added at once, the other forms are only filled in.
async function choose(kind, use) {
  $("error").textContent = "";
  try {
    const paths = await invoke("pick", { kind });
    if (paths.length) await use(paths);
    await refresh();
  } catch (e) {
    fail(e);
  }
}
const addSounds = async (paths) => {
  for (const path of paths) await invoke("add_sound", { name: "", path });
};
$("sound-file").onclick = () => choose("sounds", addSounds);
$("sound-folder").onclick = () => choose("folder", addSounds);
const fillApp = ([path]) => {
  $("path").value = path;
  $("name").value = path.split("\\").pop().replace(/\.(exe|lnk|url|bat|cmd)$/i, "");
};
$("app-file").onclick = () => choose("program", fillApp);
$("app-folder").onclick = () => choose("folder", fillApp);
$("restore-pick").onclick = () => choose("backup", ([path]) => ($("restore-path").value = path));

$("phone-audio-devices").parentElement.addEventListener("change", (e) => {
  if (e.target.id !== "phone-audio" && !$("phone-audio-devices").contains(e.target)) return;
  const devices = ["phone-in", "phone-out", "home-in", "home-out"].map((id) => $(id).value);
  invoke("set_phone_audio", { on: $("phone-audio").checked, devices }).catch(fail).finally(refresh);
});
$("autostart").onchange = () => invoke("set_autostart", { on: $("autostart").checked }).catch(fail).finally(refresh);

refresh().catch(fail);
setInterval(() => refresh().catch(fail), 3000);
