#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO/upstream/app"

# IMC 2.4.0 — Intel's download mirror now answers 403 and the Wayback snapshot
# is gone (issue #12). The same file (same SHA256) is mirrored as an archive.org item.
IMC_VERSION="2.4.0"
IMC_MSI="IMCInstaller-${IMC_VERSION}.msi"
IMC_SHA256="337609a035769f077b250b2dcc41b189d54cd86089ad08f20c3358afcd6b92b3"
IMC_EXTRACT="/tmp/imc-extract"
IMC_URL_ARCHIVE="https://archive.org/download/imcinstaller-${IMC_VERSION}/${IMC_MSI}"

# App dependencies, pinned. `level` stays on 6.x: Intel's bundled code targets that API.
APP_DEPS=(
    "deasync@0.1.33"
    "level@6.0.1"
    "requirejs@2.3.8"
    "requirejs-text@2.0.16"
    "winston@3.19.0"
    "@electron/remote@2.1.4"
)

echo "=== IMC Linux Port Setup (${IMC_VERSION}) ==="

# ---- 0. Check tools ----
for cmd in msiextract npm node; do
    command -v "$cmd" &>/dev/null || { echo "Missing: $cmd (install msitools for msiextract)"; exit 1; }
done

# ---- 1. Download and extract IMC MSI ----
if [ ! -d "$APP_DIR/script" ]; then
    MSI_PATH="${IMC_EXTRACT}/${IMC_MSI}"

    if [ -f "$MSI_PATH" ]; then
        echo "[1/5] IMC MSI already present at $MSI_PATH"
    else
        echo "[1/5] Downloading Intel Manageability Commander ${IMC_VERSION}..."
        mkdir -p "$IMC_EXTRACT"
        # -f: fail on HTTP errors instead of saving the error page as the MSI.
        # Download to .part so an interrupted transfer is never mistaken for the file.
        if ! curl -fL --progress-bar -o "${MSI_PATH}.part" "$IMC_URL_ARCHIVE"; then
            echo "Download failed. Obtain ${IMC_MSI} (SHA256 ${IMC_SHA256})"
            echo "and place it at ${MSI_PATH}, then re-run setup."
            exit 1
        fi
        mv "${MSI_PATH}.part" "$MSI_PATH"
    fi

    echo "      Verifying checksum..."
    echo "${IMC_SHA256}  ${MSI_PATH}" | sha256sum -c - || {
        echo "Checksum mismatch — ${MSI_PATH} is corrupted or a different version."
        echo "Delete it and re-run setup."
        exit 1
    }

    echo "      Extracting MSI..."
    msiextract "$MSI_PATH" -C "$IMC_EXTRACT"
    IMC_SRC="${IMC_EXTRACT}/Program Files/Intel/Intel Manageability Commander/resources/app"

    echo "      Copying app..."
    mkdir -p "$APP_DIR"
    cp -r "$IMC_SRC/." "$APP_DIR/"
else
    echo "[1/5] Upstream app already present — skipping download"
fi

# ---- 2. Install Electron ----
echo "[2/5] Installing Electron..."
cd "$REPO"
npm install --no-audit --no-fund

# ---- 3. Install app deps ----
# One install for everything: a later `npm install` in the same directory prunes
# packages that were added with --no-save, which is how deasync used to go missing.
echo "[3/5] Installing app npm deps..."
npm install --prefix "$APP_DIR" --no-save --no-audit --no-fund "${APP_DEPS[@]}"

# ---- 4. Replace Windows-only native modules ----
echo "[4/5] Replacing Windows-only native modules..."

IMR_DEST="$APP_DIR/node_modules/imrsdk"
mkdir -p "$IMR_DEST"
cp "$REPO/src/imrsdk/index.js"       "$IMR_DEST/index.js"
cp "$REPO/src/imrsdk/amt-protocol.js" "$IMR_DEST/amt-protocol.js"
cp "$REPO/src/imrsdk/amt-ider.js"    "$IMR_DEST/amt-ider.js"
cp "$REPO/src/imrsdk/package.json"   "$IMR_DEST/package.json"

KRB_DEST="$APP_DIR/node_modules/krb-ticket"
mkdir -p "$KRB_DEST"
cp "$REPO/src/stubs/krb-ticket/index.js"     "$KRB_DEST/index.js"
cp "$REPO/src/stubs/krb-ticket/package.json" "$KRB_DEST/package.json"

echo "      imrsdk    → JS IDER engine (Apache 2.0)"
echo "      krb-ticket → Linux stub (digest auth works)"
echo "      winreg    → safe on Linux (IMC has try/catch)"

# ---- 5. Patch main-electron.js for current Electron ----
echo "[5/5] Patching main-electron.js..."

# Write preload: @electron/remote shim + credential vault hooks
cp "$REPO/src/preload.js" "$APP_DIR/preload.js"

if ! grep -q "@electron/remote" "$APP_DIR/main-electron.js" 2>/dev/null; then
    sed -i '/tls-min-v1.1/d' "$APP_DIR/main-electron.js"
    sed -i '/enableRemoteModule/d' "$APP_DIR/main-electron.js"
    sed -i "s|const { app, BrowserWindow } = require('electron');|const { app, BrowserWindow, ipcMain, safeStorage } = require('electron');\nconst fs = require('fs');\nconst path = require('path');\nconst remoteMain = require('@electron/remote/main');\nremoteMain.initialize();\nfunction vaultPath(){ return path.join(app.getPath('userData'),'amtvault.json'); }\nfunction vaultRead(){ try{return JSON.parse(fs.readFileSync(vaultPath(),'utf8'));}catch(e){return{};} }\nfunction vaultWrite(d){ fs.writeFileSync(vaultPath(),JSON.stringify(d)); }\nipcMain.handle('vault:save',(_ev,h,u,p)=>{ if(!safeStorage.isEncryptionAvailable())return false; const v=vaultRead(); v[h]={u,p:safeStorage.encryptString(p).toString('base64')}; vaultWrite(v); return true; });\nipcMain.handle('vault:load',(_ev,h)=>{ if(!safeStorage.isEncryptionAvailable())return null; const v=vaultRead(); const e=v[h]; if(!e)return null; try{return{user:e.u,pass:safeStorage.decryptString(Buffer.from(e.p,'base64'))};}catch(_){return null;} });\nipcMain.handle('vault:delete',(_ev,h)=>{ const v=vaultRead(); delete v[h]; vaultWrite(v); return true; });|" \
        "$APP_DIR/main-electron.js"
    sed -i "s|nodeIntegration: true,|nodeIntegration: true,\n            contextIsolation: false,\n            preload: require('path').join(__dirname, 'preload.js'),|" \
        "$APP_DIR/main-electron.js"
    sed -i "s|win.removeMenu();|remoteMain.enable(win.webContents);\n    win.removeMenu();|" \
        "$APP_DIR/main-electron.js"
    echo "      Patched: @electron/remote shim + credential vault IPC"
else
    echo "      Already patched (re-copied preload.js)"
fi

# ---- Verify: every module the app needs at startup is actually present ----
for mod in deasync level requirejs requirejs-text winston @electron/remote imrsdk krb-ticket; do
    if [ ! -f "$APP_DIR/node_modules/$mod/package.json" ]; then
        echo "Setup incomplete: $mod missing from $APP_DIR/node_modules"
        exit 1
    fi
done

echo ""
echo "=== Setup complete ==="
echo ""
echo "Run native:  bash scripts/run.sh"
echo "Run docker:  bash scripts/run.sh docker"
echo "Run VNC:     docker run --rm --network host -p 5900:5900 \$(docker build -q .)"
