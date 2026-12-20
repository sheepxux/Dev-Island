import Foundation

/// The small extension Dev Island offers for editors built on VS Code, so a
/// click on a session can show the very terminal it runs in.
///
/// An editor keeps its terminals to itself: nothing outside it can list them
/// or bring one forward. An extension inside it can. This one does exactly
/// two things, for the Dev Island app on the same Mac and nobody else: it
/// says which shell process each terminal of its window runs, and it shows
/// the terminal that runs a given one. It reads no terminal contents, no
/// files and no settings, and makes no network request.
///
/// The extension is plain JavaScript with no build step and no dependency.
/// Its source lives here, so the file the user installs, the file the tests
/// run and the file this code describes are one and the same bytes.
public enum EditorTerminalExtension {
    public static let publisher = "devisland"
    public static let name = "terminal-jump"
    /// What the editor calls the installed extension.
    public static let identifier = "\(publisher).\(name)"
    public static let version = "1.0.0"
    public static let displayName = "Dev Island Terminal Jump"
    /// The oldest editor core the extension's few API calls exist in.
    static let minimumEngine = "^1.60.0"

    /// Bumped only with a change both sides must understand.
    static let protocolVersion = 1
    /// Where each editor window puts its socket, under the user's home.
    static let socketDirectoryRelativePath = "Library/Application Support/island-app/editors"
    /// One socket per editor window: sixteen hex digits.
    static let socketFileExtension = "sock"
    static let maximumRequestBytes = 4_096
    static let maximumTerminals = 256
    /// The longest path a Unix socket can have on macOS.
    static let maximumSocketPathBytes = 103

    public static var vsixFileName: String { "dev-island-\(name)-\(version).vsix" }

    /// The installable package: a zip in the layout an editor expects.
    public static var vsix: Data {
        StoredZipArchive.data(entries: [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("extension.vsixmanifest", Data(vsixManifest.utf8)),
            ("extension/package.json", Data(packageManifest.utf8)),
            ("extension/extension.js", Data(source.utf8)),
            ("extension/README.md", Data(readme.utf8)),
            ("extension/LICENSE.txt", Data(license.utf8)),
        ])
    }

    static let description =
        "Lets the Dev Island app on this Mac show the terminal a coding agent session runs in."

    static var packageManifest: String {
        """
        {
          "name": "\(name)",
          "displayName": "\(displayName)",
          "description": "\(description)",
          "version": "\(version)",
          "publisher": "\(publisher)",
          "license": "MIT",
          "engines": { "vscode": "\(minimumEngine)" },
          "categories": ["Other"],
          "extensionKind": ["ui"],
          "main": "./extension.js",
          "activationEvents": ["onStartupFinished"],
          "capabilities": {
            "untrustedWorkspaces": { "supported": true },
            "virtualWorkspaces": true
          }
        }

        """
    }

    static var vsixManifest: String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
          <Metadata>
            <Identity Language="en-US" Id="\(name)" Version="\(version)" Publisher="\(publisher)" />
            <DisplayName>\(displayName)</DisplayName>
            <Description xml:space="preserve">\(description)</Description>
            <Tags></Tags>
            <Categories>Other</Categories>
            <GalleryFlags>Public</GalleryFlags>
            <Properties>
              <Property Id="Microsoft.VisualStudio.Code.Engine" Value="\(minimumEngine)" />
              <Property Id="Microsoft.VisualStudio.Code.ExtensionDependencies" Value="" />
              <Property Id="Microsoft.VisualStudio.Code.ExtensionPack" Value="" />
              <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui" />
              <Property Id="Microsoft.VisualStudio.Code.LocalizedLanguages" Value="" />
            </Properties>
            <License>extension/LICENSE.txt</License>
          </Metadata>
          <Installation>
            <InstallationTarget Id="Microsoft.VisualStudio.Code" />
          </Installation>
          <Dependencies />
          <Assets>
            <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
            <Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/README.md" Addressable="true" />
            <Asset Type="Microsoft.VisualStudio.Services.Content.License" Path="extension/LICENSE.txt" Addressable="true" />
          </Assets>
        </PackageManifest>

        """
    }

    static let contentTypes = """
        <?xml version="1.0" encoding="utf-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension=".json" ContentType="application/json" /><Default Extension=".vsixmanifest" ContentType="text/xml" /><Default Extension=".js" ContentType="application/javascript" /><Default Extension=".md" ContentType="text/markdown" /><Default Extension=".txt" ContentType="text/plain" /></Types>

        """

    static let readme = """
        # Dev Island Terminal Jump

        Installed by the Dev Island app. When you click a coding agent session
        in Dev Island and that session runs in one of this editor's terminals,
        this extension shows that terminal.

        What it does, and all it does:

        - Each editor window opens a socket in
          `~/Library/Application Support/island-app/editors`, a folder only
          your user can enter.
        - Asked over that socket, it answers with the process ids of the shells
          its terminals run, the folder or workspace file the window has open,
          and whether the window is a remote one.
        - Asked to, it shows the terminal that runs a given shell.

        It reads nothing a terminal shows, opens no files, changes no settings
        and makes no network request. It does nothing outside macOS.

        Remove it from the editor's Extensions view, or from Dev Island's
        Settings.

        """

    static let license = """
        MIT License

        Copyright (c) 2026 Dev Island contributors

        Permission is hereby granted, free of charge, to any person obtaining a copy
        of this software and associated documentation files (the "Software"), to deal
        in the Software without restriction, including without limitation the rights
        to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
        copies of the Software, and to permit persons to whom the Software is
        furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all
        copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
        IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
        FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
        AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
        LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
        SOFTWARE.

        """

    /// The whole extension.
    static let source = #"""
        'use strict';
        // Dev Island Terminal Jump. Installed and managed by Dev Island.
        //
        // Answers two questions from the Dev Island app on this Mac, over a
        // socket only the current user can reach: which shell processes this
        // window's terminals run, and "show the terminal that runs this one".
        // It reads nothing a terminal shows, opens no files, changes no
        // settings and makes no network request.
        const vscode = require('vscode');
        const net = require('net');
        const fs = require('fs');
        const os = require('os');
        const path = require('path');
        const crypto = require('crypto');

        const PROTOCOL = 1;
        const DIRECTORY = path.join(os.homedir(), 'Library', 'Application Support', 'island-app', 'editors');
        const SOCKET_NAME = /^[a-f0-9]{16}\.sock$/;
        const MAXIMUM_PATH_BYTES = 103;
        const MAXIMUM_REQUEST_BYTES = 4096;
        const MAXIMUM_TERMINALS = 256;
        const MAXIMUM_SOCKETS = 64;
        const PROCESS_ID_WAIT_MS = 300;
        const CONNECTION_WAIT_MS = 2000;
        const PROBE_WAIT_MS = 500;
        const ABANDONED_AFTER_MS = 60000;
        const RECHECK_MS = 30000;

        let server = null;
        let socketPath = null;
        let recheck = null;

        // A terminal that is still starting has no process yet, and one that
        // failed to start never will. Neither may hold up an answer.
        function processId(terminal) {
          return Promise.race([
            Promise.resolve(terminal.processId).catch(() => undefined),
            new Promise((resolve) => setTimeout(() => resolve(undefined), PROCESS_ID_WAIT_MS)),
          ]);
        }

        async function shells() {
          const found = [];
          await Promise.all(vscode.window.terminals.slice(0, MAXIMUM_TERMINALS).map(async (terminal) => {
            const pid = await processId(terminal);
            if (Number.isInteger(pid) && pid > 1) found.push({ terminal, pid });
          }));
          return found;
        }

        // What opening would bring this window forward: its workspace file,
        // or its one folder. A window with several loose folders, or none,
        // has no such thing.
        function workspace() {
          const file = vscode.workspace.workspaceFile;
          if (file) return file.scheme === 'file' ? file.fsPath : null;
          const folders = vscode.workspace.workspaceFolders || [];
          if (folders.length === 1 && folders[0].uri.scheme === 'file') return folders[0].uri.fsPath;
          return null;
        }

        async function answer(request) {
          if (request === null || typeof request !== 'object' || request.v !== PROTOCOL) {
            return { v: PROTOCOL, error: 'unsupported' };
          }
          if (request.op === 'list') {
            return {
              v: PROTOCOL,
              remote: vscode.env.remoteName ? String(vscode.env.remoteName) : null,
              workspace: workspace(),
              terminals: (await shells()).map((shell) => ({ pid: shell.pid })),
            };
          }
          if (request.op === 'focus' && Number.isInteger(request.pid)) {
            const shell = (await shells()).find((candidate) => candidate.pid === request.pid);
            if (!shell) return { v: PROTOCOL, ok: false };
            shell.terminal.show(false);
            return { v: PROTOCOL, ok: true };
          }
          return { v: PROTOCOL, error: 'unsupported' };
        }

        // One request line, one answer line, then the connection ends.
        function serve(connection) {
          let received = Buffer.alloc(0);
          let answered = false;
          connection.setTimeout(CONNECTION_WAIT_MS, () => connection.destroy());
          connection.on('error', () => connection.destroy());
          connection.on('data', (chunk) => {
            if (answered) return;
            received = Buffer.concat([received, chunk]);
            const end = received.indexOf(0x0a);
            if (end < 0 ? received.length > MAXIMUM_REQUEST_BYTES : end > MAXIMUM_REQUEST_BYTES) {
              connection.destroy();
              return;
            }
            if (end < 0) return;
            answered = true;
            let request = null;
            try {
              request = JSON.parse(received.subarray(0, end).toString('utf8'));
            } catch (_) {
              request = null;
            }
            answer(request)
              .catch(() => ({ v: PROTOCOL, error: 'failed' }))
              .then((result) => connection.end(JSON.stringify(result) + '\n'));
          });
        }

        // A window that crashed leaves its socket behind. One is removed here
        // only when it is this user's, has been there for a minute, and
        // refuses a connection. A window that is just starting has a socket
        // that refuses too, for a moment, and is younger than that.
        function removeIfNothingAnswers(file) {
          return new Promise((resolve) => {
            let isSocket = false;
            try {
              const info = fs.lstatSync(file);
              isSocket = info.isSocket() && info.uid === process.getuid()
                && Date.now() - info.ctimeMs > ABANDONED_AFTER_MS;
            } catch (_) {
              isSocket = false;
            }
            if (!isSocket) {
              resolve();
              return;
            }
            const probe = net.createConnection(file);
            const finish = (dead) => {
              probe.destroy();
              if (dead) {
                try {
                  fs.unlinkSync(file);
                } catch (_) {
                  // Another window removed it first.
                }
              }
              resolve();
            };
            probe.setTimeout(PROBE_WAIT_MS, () => finish(false));
            probe.once('connect', () => finish(false));
            probe.once('error', (error) => finish(Boolean(error) && error.code === 'ECONNREFUSED'));
          });
        }

        async function removeAbandonedSockets() {
          let names = [];
          try {
            names = fs.readdirSync(DIRECTORY);
          } catch (_) {
            return;
          }
          const sockets = names.filter((name) => SOCKET_NAME.test(name)).slice(0, MAXIMUM_SOCKETS);
          await Promise.all(sockets.map((name) => removeIfNothingAnswers(path.join(DIRECTORY, name))));
        }

        function stop() {
          const listener = server;
          const file = socketPath;
          server = null;
          socketPath = null;
          if (recheck) clearInterval(recheck);
          recheck = null;
          if (listener) listener.close();
          if (file) {
            try {
              fs.unlinkSync(file);
            } catch (_) {
              // Already gone.
            }
          }
        }

        async function activate(context) {
          if (process.platform !== 'darwin') return;
          try {
            fs.mkdirSync(DIRECTORY, { recursive: true, mode: 0o700 });
            const info = fs.lstatSync(DIRECTORY);
            // Only a folder of this user's that nobody else can write to.
            if (!info.isDirectory() || info.uid !== process.getuid() || (info.mode & 0o022) !== 0) return;
          } catch (_) {
            return;
          }
          await removeAbandonedSockets();
          if (!(await listen())) return;
          // Should the socket's file ever go missing, the window opens a new
          // one, so that it does not stay unreachable until it is reloaded.
          recheck = setInterval(() => {
            if (!socketPath || fs.existsSync(socketPath)) return;
            const listener = server;
            server = null;
            socketPath = null;
            if (listener) listener.close();
            listen();
          }, RECHECK_MS);
          if (typeof recheck.unref === 'function') recheck.unref();
          context.subscriptions.push({ dispose: stop });
        }

        async function listen() {
          const candidate = path.join(DIRECTORY, crypto.randomBytes(8).toString('hex') + '.sock');
          if (Buffer.byteLength(candidate) > MAXIMUM_PATH_BYTES) return false;
          const listener = net.createServer(serve);
          const listening = await new Promise((resolve) => {
            listener.once('error', () => resolve(false));
            listener.listen(candidate, () => resolve(true));
          });
          if (!listening) return false;
          listener.on('error', () => {});
          try {
            fs.chmodSync(candidate, 0o600);
          } catch (_) {
            // The folder already keeps everyone else out.
          }
          server = listener;
          socketPath = candidate;
          return true;
        }

        function deactivate() {
          stop();
        }

        module.exports = { activate, deactivate };

        """#
}

/// A zip with every entry stored uncompressed and a fixed date, so the same
/// input always gives the same bytes. Enough for a package of a few small
/// text files; not a general archiver.
enum StoredZipArchive {
    static func data(entries: [(path: String, data: Data)]) -> Data {
        var archive = Data()
        var directory = Data()
        for entry in entries {
            let name = Data(entry.path.utf8)
            let checksum = crc32(entry.data)
            let offset = UInt32(archive.count)
            let size = UInt32(entry.data.count)

            archive.append(littleEndian: UInt32(0x0403_4B50))
            archive.append(header(checksum: checksum, size: size, nameLength: name.count))
            archive.append(name)
            archive.append(entry.data)

            directory.append(littleEndian: UInt32(0x0201_4B50))
            directory.append(littleEndian: UInt16(20))            // made by: 2.0, FAT attributes
            directory.append(header(checksum: checksum, size: size, nameLength: name.count))
            directory.append(littleEndian: UInt16(0))             // comment length
            directory.append(littleEndian: UInt16(0))             // disk number
            directory.append(littleEndian: UInt16(0))             // internal attributes
            directory.append(littleEndian: UInt32(0))             // external attributes
            directory.append(littleEndian: offset)
            directory.append(name)
        }
        let directoryOffset = UInt32(archive.count)
        archive.append(directory)
        archive.append(littleEndian: UInt32(0x0605_4B50))
        archive.append(littleEndian: UInt16(0))                   // this disk
        archive.append(littleEndian: UInt16(0))                   // directory disk
        archive.append(littleEndian: UInt16(entries.count))
        archive.append(littleEndian: UInt16(entries.count))
        archive.append(littleEndian: UInt32(directory.count))
        archive.append(littleEndian: directoryOffset)
        archive.append(littleEndian: UInt16(0))                   // comment length
        return archive
    }

    /// The fields the local header and the directory entry share.
    private static func header(checksum: UInt32, size: UInt32, nameLength: Int) -> Data {
        var fields = Data()
        fields.append(littleEndian: UInt16(20))                   // needed to extract: 2.0
        fields.append(littleEndian: UInt16(0x0800))               // names are UTF-8
        fields.append(littleEndian: UInt16(0))                    // stored
        fields.append(littleEndian: UInt16(0))                    // time 00:00:00
        fields.append(littleEndian: UInt16(0x0021))               // date 1980-01-01
        fields.append(littleEndian: checksum)
        fields.append(littleEndian: size)                         // compressed
        fields.append(littleEndian: size)                         // uncompressed
        fields.append(littleEndian: UInt16(nameLength))
        fields.append(littleEndian: UInt16(0))                    // extra length
        return fields
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in
            value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
    }

    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { checksum, byte in
            table[Int((checksum ^ UInt32(byte)) & 0xFF)] ^ (checksum >> 8)
        }
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
