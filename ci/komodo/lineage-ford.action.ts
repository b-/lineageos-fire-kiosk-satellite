// Komodo Action "lineage-ford". DRAFT.
// Runs in Komodo core (VM 126); does the heavy lifting on server "build-vm" (VM 140).
// Trigger: Run button, or GitHub push webhook on branch `komodo-deploy`.
// Args: DEPLOY=true|false (webhook runs also get WEBHOOK_BRANCH / WEBHOOK_BODY).

const SERVER = "build-vm";
const CONTAINER = "lineage-18.1-ford-build";
const MAX_HOURS = 12;
const DEPLOY = String(ARGS.DEPLOY ?? "true") === "true";

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function containerState() {
  try {
    const c = await komodo.read("InspectDockerContainer", { server: SERVER, container: CONTAINER });
    return c.State;
  } catch {
    return undefined; // container doesn't exist (yet)
  }
}

// Remember the previous run so we don't mistake the old exited container for the new one.
const before = (await containerState())?.StartedAt;
if ((await containerState())?.Status === "running") {
  throw new Error("🚫 a build is already running on build-vm");
}

console.log("🔄 Pulling fork + starting build on build-vm");
const pull = await komodo.execute_and_poll("PullRepo", { repo: "lineage-ford-build" });
if (!pull.success) throw new Error("❌ PullRepo lineage-ford-build failed (see its Update log)");

const deadline = Date.now() + MAX_HOURS * 3600_000;
let lastLog = 0;
while (true) {
  const s = await containerState();
  const isNewRun = s && s.StartedAt !== before;
  if (isNewRun && s.Status === "exited") {
    if (s.ExitCode !== 0) throw new Error(`❌ build container exited with ${s.ExitCode}`);
    console.log("✅ build finished");
    break;
  }
  if (Date.now() > deadline) throw new Error(`⏰ build still not done after ${MAX_HOURS}h`);
  if (Date.now() - lastLog > 15 * 60_000) {
    console.log(`⏳ ${s?.Status ?? "waiting for container"} (started ${s?.StartedAt ?? "?"})`);
    lastLog = Date.now();
  }
  await sleep(60_000);
}

if (!DEPLOY) {
  console.log("⏭️ DEPLOY=false, skipping flash");
} else {
  console.log("📱 Flashing tablet via TWRP");
  const dep = await komodo.execute_and_poll("PullRepo", { repo: "lineage-ford-deploy" });
  if (!dep.success) throw new Error("❌ deploy failed (see lineage-ford-deploy Update log)");
  console.log("🎉 flashed and booted");
}
