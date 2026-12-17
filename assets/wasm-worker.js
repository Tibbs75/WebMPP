/* =========================================================================
   WebMPP — In-Browser WebAssembly Worker (Swift MPPWriter via WASI Preview 1)
   Runs 100% locally inside the user's browser tab — zero files ever leave the device.
   ========================================================================= */
importScripts('./vendor/wasi-shim.js');
const { WASI, File, OpenFile, PreopenDirectory, ConsoleStdout } = self.BrowserWasiShim;

const WASM_URL = new URL('../wasm/xml2mpp.wasm', self.location.href).href;
let compiledModule = null;
let loadPromise = null;

async function ensureModule() {
  if (compiledModule) return compiledModule;
  if (!loadPromise) {
    loadPromise = (async () => {
      const t0 = performance.now();
      const resp = await fetch(WASM_URL, { cache: 'default' });
      if (!resp.ok) {
        throw new Error(`Could not load .mpp WebAssembly engine (HTTP ${resp.status})`);
      }
      let mod;
      try {
        if (typeof WebAssembly.compileStreaming === 'function') {
          mod = await WebAssembly.compileStreaming(resp.clone());
        } else {
          mod = await WebAssembly.compile(await resp.arrayBuffer());
        }
      } catch (_) {
        // Fallback when static host doesn't serve application/wasm MIME type
        mod = await WebAssembly.compile(await resp.arrayBuffer());
      }
      compiledModule = mod;
      return { mod, loadMs: Math.round(performance.now() - t0) };
    })();
  }
  const res = await loadPromise;
  return res.mod;
}

function concatBytes(chunks) {
  let total = 0;
  for (const c of chunks) total += c.byteLength;
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    out.set(c, off);
    off += c.byteLength;
  }
  return out;
}

/** Execute xml2mpp.wasm inside a fresh isolated WASI instance with an in-memory root filesystem. */
async function runXml2Mpp(args, inputFiles) {
  const mod = await ensureModule();
  const stdoutChunks = [];
  const stderrChunks = [];

  const entries = new Map();
  for (const [name, bytes] of Object.entries(inputFiles)) {
    entries.set(name, new File(bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)));
  }
  const rootDir = new PreopenDirectory('/', entries);

  const fds = [
    new OpenFile(new File(new Uint8Array(0))),                       // fd 0: stdin
    new ConsoleStdout(buf => stdoutChunks.push(new Uint8Array(buf))),// fd 1: stdout
    new ConsoleStdout(buf => stderrChunks.push(new Uint8Array(buf))),// fd 2: stderr
    rootDir                                                          // fd 3: preopened '/'
  ];

  const wasi = new WASI(['xml2mpp', ...args], ['LC_ALL=C.UTF-8', 'LANG=C.UTF-8'], fds, { debug: false });
  const instance = await WebAssembly.instantiate(mod, {
    wasi_snapshot_preview1: wasi.wasiImport
  });

  let exitCode;
  try {
    exitCode = wasi.start(instance);
  } catch (err) {
    const dec = new TextDecoder('utf-8');
    const stderr = dec.decode(concatBytes(stderrChunks)).trim();
    if (stderr) {
      throw new Error(`${err && err.message ? err.message : String(err)}: ${stderr}`);
    }
    throw err;
  }
  const dec = new TextDecoder('utf-8');
  const stdout = dec.decode(concatBytes(stdoutChunks)).trim();
  const stderr = dec.decode(concatBytes(stderrChunks)).trim();
  return { exitCode, stdout, stderr, files: rootDir.dir.contents };
}

self.onmessage = async (ev) => {
  const msg = ev.data || {};
  const { id, type } = msg;
  try {
    if (type === 'init') {
      const t0 = performance.now();
      await ensureModule();
      self.postMessage({ id, type: 'ready', loadMs: Math.round(performance.now() - t0) });
      return;
    }

    if (type === 'read') {
      const mppBytes = new Uint8Array(msg.data);
      const res = await runXml2Mpp(['--read', '/in.mpp', '/out.xml'], { 'in.mpp': mppBytes });
      const outFile = res.files.get('out.xml');
      if (res.exitCode !== 0 || !outFile || !outFile.data.byteLength) {
        throw new Error(res.stderr || res.stdout || `Failed to read .mpp file (exit ${res.exitCode})`);
      }
      const xml = new TextDecoder('utf-8').decode(outFile.data);
      self.postMessage({ id, ok: true, xml });
      return;
    }

    if (type === 'write') {
      const enc = new TextEncoder();
      const files = { 'in.xml': enc.encode(msg.xml || '') };
      const args = ['/in.xml', '/out.mpp'];
      if (msg.templateData && msg.templateData.byteLength) {
        files['tpl.mpp'] = new Uint8Array(msg.templateData);
        args.push('--template', '/tpl.mpp');
      }
      if (msg.stylesJson) {
        files['styles.json'] = enc.encode(msg.stylesJson);
        args.push('--styles', '/styles.json');
      }
      const res = await runXml2Mpp(args, files);
      const outFile = res.files.get('out.mpp');
      if (res.exitCode !== 0 || !outFile || !outFile.data.byteLength) {
        throw new Error(res.stderr || res.stdout || `Failed to write .mpp file (exit ${res.exitCode})`);
      }
      // Copy into a standalone ArrayBuffer so it can be transferred zero-copy
      const outBuf = outFile.data.slice().buffer;
      self.postMessage({ id, ok: true, data: outBuf }, [outBuf]);
      return;
    }

    throw new Error(`Unknown worker request: ${type}`);
  } catch (err) {
    self.postMessage({ id, ok: false, error: (err && err.message) ? err.message : String(err) });
  }
};
