import Foundation

/// Standard Hermes Desktop runtime plugin. Its only effect is a user-requested
/// navigation through the public SDK; it sends no prompts or approval decisions.
enum HermesDesktopNavigationPlugin {
    static let pluginID = "dev-island-navigation"
    static let marker = "Dev Island managed Hermes Desktop navigation"
    static let route = "/dev-island-open"

    static let source = Data(#"""
    // Dev Island managed Hermes Desktop navigation v1
    import { createElement, useEffect, useState } from 'react';
    import { host, ROUTES_AREA } from '@hermes/plugin-sdk';

    const path = '/dev-island-open';
    const seen = new Set();
    const text = () => navigator.language.startsWith('zh')
      ? { opening: '正在打开会话…', failed: '未能打开会话，请在 Hermes 会话列表中选择。', back: '返回会话列表' }
      : { opening: 'Opening conversation…', failed: 'Could not open the conversation. Select it in Hermes.', back: 'Back to conversations' };

    export function parseRequest(hash, now = Date.now()) {
      if (typeof hash !== 'string' || hash.length > 2048) return null;
      let url;
      try { url = new URL(hash.replace(/^#/, ''), 'https://dev-island.invalid'); }
      catch { return null; }
      if (url.pathname !== path || url.hash) return null;
      const keys = [...url.searchParams.keys()];
      if (keys.length !== 3 || new Set(keys).size !== 3
          || !keys.every(key => ['session', 'expires', 'attempt'].includes(key))) return null;
      const session = url.searchParams.get('session');
      const expires = Number(url.searchParams.get('expires'));
      const attempt = url.searchParams.get('attempt');
      if (!/^[A-Za-z0-9_.:-]{1,256}$/.test(session ?? '')
          || !/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(attempt ?? '')
          || !Number.isSafeInteger(expires) || expires < now || expires > now + 15000) return null;
      return { session, expires, attempt };
    }

    export async function openRequest(request, current, sdk = host) {
      if (!request || !current() || Date.now() > request.expires) return false;
      const routes = await sdk.profileRoutes();
      const owners = routes.filter(route => route.connectionId === 'local'
        && route.mode === 'local' && route.profile === 'default' && route.targetProfile === 'default');
      if (owners.length !== 1 || !current() || Date.now() > request.expires) return false;
      await sdk.openSession(request.session, {
        route: owners[0], intent: 'stack', awaitHydration: true,
        hydrationTimeoutMs: 3000, retryHydrationTimeoutOnce: false
      });
      return true;
    }

    const plugin = {
      id: 'dev-island-navigation',
      name: 'Dev Island Navigation',
      description: 'Open a verified local conversation from Dev Island.',
      defaultEnabled: true,
      register(ctx) {
        let active = true;
        ctx.onDispose(() => { active = false; });
        function OpenConversation() {
          const [hash, setHash] = useState(() => window.location.hash);
          const [failed, setFailed] = useState(false);
          useEffect(() => ctx.addEventListener(window, 'hashchange', () => {
            setHash(window.location.hash);
          }), []);
          useEffect(() => {
            const request = parseRequest(hash);
            if (!request) { setFailed(true); return; }
            if (seen.has(request.attempt)) return;
            seen.add(request.attempt);
            if (seen.size > 16) seen.delete(seen.values().next().value);
            setFailed(false);
            const current = () => active && window.location.hash === hash;
            void openRequest(request, current).then(opened => {
              if (!opened && current()) setFailed(true);
            }).catch(() => {
              if (!active) return;
              if (current()) setFailed(true);
              else host.notify({ kind: 'error', message: text().failed });
            });
          }, [hash]);
          const labels = text();
          return createElement('div', { style: { padding: 24 } },
            createElement('p', { role: 'status' }, failed ? labels.failed : labels.opening),
            failed && createElement('button', { type: 'button', onClick: () => host.navigate('/') }, labels.back));
        }
        ctx.register({ id: 'open', area: ROUTES_AREA, data: { path },
          render: () => createElement(OpenConversation) });
      }
    };
    export default plugin;
    """#.utf8)
}

/// The official loader requires a real directory under HERMES_HOME. This is a
/// small runtime copy, independent of the native observer's T7 storage binding.
public enum HermesDesktopNavigationInstaller {
    public static func fileURL(configURL: URL? = nil) -> URL {
        (configURL ?? LocalAgentDescriptor.hermes.configURL).deletingLastPathComponent()
            .appendingPathComponent("desktop-plugins/dev-island-navigation/plugin.js")
    }

    public static func isInstalled(configURL: URL? = nil) -> Bool {
        StandalonePluginFileEditor.isInstalled(at: fileURL(configURL: configURL),
            expected: HermesDesktopNavigationPlugin.source, marker: HermesDesktopNavigationPlugin.marker)
    }

    /// Explicit installation only; never changes another plugin or a saved
    /// enable/disable choice. Hermes owns loading and activation of this file.
    @discardableResult
    public static func install(configURL: URL? = nil) throws -> URL {
        let url = fileURL(configURL: configURL)
        if !isInstalled(configURL: configURL) {
            try StandalonePluginFileEditor.install(at: url, expected: HermesDesktopNavigationPlugin.source,
                                                   marker: HermesDesktopNavigationPlugin.marker)
        }
        return url
    }

    public static func uninstall(configURL: URL? = nil) throws {
        try StandalonePluginFileEditor.uninstall(at: fileURL(configURL: configURL),
                                                 marker: HermesDesktopNavigationPlugin.marker)
    }
}
