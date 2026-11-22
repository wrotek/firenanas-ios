// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

(function(config, userscript) {
  let state;
  let lastURL;
  function evaluate() {
    const u = new URL(location.href);
    if (!['https:', 'http:'].includes(u.protocol) || !u.hostname ||
        u.hostname === 'localhost' || u.hostname.endsWith('.localhost') ||
        u.hostname.startsWith('127.') || u.hostname === '[::1]') return;
    if (!(Object.prototype.hasOwnProperty.call(config.siteOverrides, u.hostname) ? config.siteOverrides[u.hostname] : config.enabled)) return;
    if (lastURL === u.href) return;
    lastURL = u.href;
    const url = u.origin + u.pathname + u.search;
    const matches = patterns => patterns.some(p => new RegExp(p).test(url));
    if (!matches(config.inclusions) || matches(config.exclusions)) return;
    state = globalThis[config.state] ||= { commands: new Map(), error: null };
    const uniqueID = () => {
      if (crypto.randomUUID) return crypto.randomUUID();
      const bytes = crypto.getRandomValues(new Uint8Array(16));
      bytes[6] = (bytes[6] & 15) | 64;
      bytes[8] = (bytes[8] & 63) | 128;
      const hex = Array.from(bytes, value => value.toString(16).padStart(2, '0')).join('');
      return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
    };
    const style = css => {
      const el = document.createElement('style');
      el.textContent = css;
      const root = document.head || document.documentElement;
      if (root) root.append(el);
      else document.addEventListener('DOMContentLoaded', () => document.head.append(el), {once: true});
      return el;
    };
    const api = {};
    for (const op of config.operations) {
      api[op] = async (...args) => {
        const handler = window.webkit.messageHandlers[op];
        if (op === 'getValue') {
          const found = await handler.postMessage([args[0]]);
          return found.length ? found[0] : args[1];
        }
        const result = await handler.postMessage(args);
        if (op === 'listValues') return result;
      };
    }
    if (config.grants.includes("GM.addStyle")) api.addStyle = style;
    const xhr = options => {
      const {onload, onerror, onabort, ontimeout, ...wire} = options;
      const id = uniqueID();
      const handler = window.webkit.messageHandlers.xmlHttpRequest;
      let aborted = false;
      const promise = (async () => {
        try {
          if (wire.responseType && !['json', 'text', 'arraybuffer'].includes(wire.responseType)) throw Error('Unsupported response type');
          const result = await handler.postMessage([id, wire]);
          if (wire.responseType === 'arraybuffer') {
            result.response = Uint8Array.from(atob(result.encoded), c => c.charCodeAt(0)).buffer;
            delete result.encoded;
          } else result.response = wire.responseType === 'json' ? JSON.parse(result.responseText) : result.responseText;
          onload?.(result);
          return result;
        } catch (error) {
          if (aborted) onabort?.(error);
          else if (String(error).includes('Timed out')) ontimeout?.(error);
          else onerror?.(error);
          throw error;
        }
      })();
      promise.abort = () => { aborted = true; handler.postMessage([id]).catch(() => {}); };
      return promise;
    };
    if (config.grants.includes("GM.xmlHttpRequest")) api.xmlHttpRequest = xhr;
    const resources = new Map(Object.entries(config.resources));
    const resourceText = name => resources.has(name)
      ? new TextDecoder().decode(Uint8Array.from(atob(resources.get(name)), c => c.charCodeAt(0))) : undefined;
    const resourceURL = name => resources.has(name) ? 'data:application/octet-stream;base64,' + resources.get(name) : undefined;
    if (config.grants.includes("GM.getResourceText")) api.getResourceText = async name => resourceText(name);
    if (config.grants.includes("GM.getResourceUrl")) api.getResourceUrl = async name => resourceURL(name);
    if (config.grants.includes("GM.getResourceURL")) api.getResourceURL = async name => resourceURL(name);
    const register = (label, callback) => {
      if (typeof label !== 'string' || typeof callback !== 'function') throw TypeError('Expected label and function');
      const id = uniqueID();
      state.commands.set(id, {label, callback});
      return id;
    };
    const unregister = id => state.commands.delete(id);
    if (config.grants.includes('GM.registerMenuCommand')) api.registerMenuCommand = register;
    if (config.grants.includes('GM.unregisterMenuCommand')) api.unregisterMenuCommand = unregister;
    const copy = text => window.webkit.messageHandlers.setClipboard.postMessage([text]);
    const openTab = url => window.webkit.messageHandlers.openInTab.postMessage([url]);
    const notify = (details, title) => {
      const text = typeof details === 'string' ? details : details.text;
      const heading = typeof details === 'string' ? title : details.title;
      return window.webkit.messageHandlers.notification.postMessage([heading || config.name, text]);
    };
    if (config.grants.includes('GM.setClipboard')) api.setClipboard = copy;
    if (config.grants.includes('GM.openInTab')) api.openInTab = openTab;
    if (config.grants.includes('GM.notification')) api.notification = notify;
    const run = () => userscript(
      api,
      config.grants.includes("GM_addStyle") ? style : undefined,
      config.grants.includes("GM_xmlhttpRequest") ? xhr : undefined,
      config.grants.includes("GM_getResourceText") ? resourceText : undefined,
      config.grants.includes("GM_getResourceURL") ? resourceURL : undefined,
      config.grants.includes("GM_registerMenuCommand") ? register : undefined,
      config.grants.includes("GM_unregisterMenuCommand") ? unregister : undefined,
      config.grants.includes('GM_setClipboard') ? copy : undefined,
      config.grants.includes('GM_openInTab') ? openTab : undefined,
      config.grants.includes('GM_notification') ? notify : undefined);
    const execute = () => run().catch(error => {
      state.error = String(error).slice(0, 2048);
      console.error(config.name, error);
      if (config.isolated) window.webkit.messageHandlers.reportError.postMessage([state.error]).catch(() => {});
    });
    if (config.idle) setTimeout(execute, 0); else execute();
  }
  evaluate();
  if (config.watchURL && ['http:', 'https:'].includes(location.protocol)) {
    state = globalThis[config.state] ||= { commands: new Map(), error: null };
    if (state.timer) return;
    state.timer = setInterval(() => { if (location.href !== lastURL) evaluate(); }, 500);
  }
})
