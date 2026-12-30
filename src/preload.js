'use strict';
// IMC builds its log and report paths from %APPDATA%, which does not exist on
// Linux; path.join(undefined, ...) then throws and the window stays blank.
// Point it at the XDG config dir before any IMC script runs.
if (!process.env.APPDATA) {
    const os = require('os');
    const path = require('path');
    // XDG spec: a relative XDG_CONFIG_HOME is invalid and must be ignored.
    const xdg = process.env.XDG_CONFIG_HOME;
    const dir = xdg && path.isAbsolute(xdg) ? xdg : path.join(os.homedir(), '.config');
    try { require('fs').mkdirSync(dir, { recursive: true }); } catch (_) { /* IMC reports its own error */ }
    process.env.APPDATA = dir;
}

// Compatibility shim: expose @electron/remote as electron.remote
// Required because Electron 14+ removed the built-in remote module.
// IMC's minified main.js calls require('electron').remote.* throughout.
const remote = require('@electron/remote');
Object.defineProperty(require('electron'), 'remote', { get: () => remote });

// --- AMT Credential Vault (step 3) ---
// Intercepts the auth dialog DOM to auto-fill and offer to save passwords.
// Uses safeStorage (OS keyring) via ipcRenderer → main process vault handlers.
const { ipcRenderer } = require('electron');

// Track which hostname the Connect button was last clicked for.
let _pendingHost = null;

window.addEventListener('DOMContentLoaded', () => {
    // Capture-phase click listener: fires before IMC's own listeners.
    document.addEventListener('click', (e) => {
        // Walk up from the clicked element to find the computerListItemView container.
        const view = e.target.closest('.computerListItemView');
        if (!view) return;
        // The Connect button or anywhere inside the card triggers this.
        const hostnameEl = view.querySelector('[id="id-clivDetailsHostname"]');
        if (hostnameEl && hostnameEl.textContent.trim()) {
            _pendingHost = hostnameEl.textContent.trim();
        }
    }, true);

    // MutationObserver: watch for the auth dialog to appear in the DOM.
    const observer = new MutationObserver(() => {
        const userInput = document.getElementById('id-authDlg-username');
        const passInput = document.getElementById('id-authDlg-password');

        if (!userInput || !passInput || userInput._vaultWired) return;
        userInput._vaultWired = true;

        const host = _pendingHost;

        // Auto-fill from vault if we have saved credentials.
        if (host) {
            ipcRenderer.invoke('vault:load', host).then((cred) => {
                if (!cred) return;
                if (!userInput.value) {
                    userInput.value = cred.user;
                    userInput.dispatchEvent(new Event('input', { bubbles: true }));
                }
                if (!passInput.value) {
                    passInput.value = cred.pass;
                    passInput.dispatchEvent(new Event('input', { bubbles: true }));
                }
                // Mark "Remember" checkbox as checked since we found saved creds.
                const chk = document.getElementById('_amt-remember-cb');
                if (chk) chk.checked = true;
            }).catch(() => {});
        }

        // Inject "Remember credentials" checkbox into the auth dialog.
        const container = passInput.closest('div') || passInput.parentElement;
        if (container && !document.getElementById('_amt-remember-cb')) {
            const label = document.createElement('label');
            label.style.cssText = 'display:block;margin-top:6px;font-size:12px;cursor:pointer';
            const cb = document.createElement('input');
            cb.type = 'checkbox';
            cb.id   = '_amt-remember-cb';
            cb.style.marginRight = '5px';
            label.appendChild(cb);
            label.appendChild(document.createTextNode('Remember credentials'));
            container.parentElement ? container.parentElement.appendChild(label)
                                    : container.appendChild(label);
        }

        // Hook the dialog OK button to save credentials when "Remember" is checked.
        // Scope to the OK button specifically (not Cancel) by matching button value/text.
        const authArea = passInput.closest('[id]') || passInput.closest('div');
        if (authArea) {
            authArea.addEventListener('click', (e) => {
                const btn = e.target.closest('input[type="button"], button');
                if (!btn) return;
                // Only save on OK — skip Cancel and our own checkbox
                const btnText = (btn.value || btn.textContent || '').trim().toLowerCase();
                if (btnText === 'cancel' || btnText === '' || btn.id === '_amt-remember-cb') return;
                const cb = document.getElementById('_amt-remember-cb');
                if (!cb || !cb.checked) return;
                const h = host || _pendingHost;
                const u = (document.getElementById('id-authDlg-username') || {}).value;
                const p = (document.getElementById('id-authDlg-password') || {}).value;
                if (h && u && p) ipcRenderer.invoke('vault:save', h, u, p).catch(() => {});
            }, true);
        }
    });

    observer.observe(document.body, { childList: true, subtree: true });
});
