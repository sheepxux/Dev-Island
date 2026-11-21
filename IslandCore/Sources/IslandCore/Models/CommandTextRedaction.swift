import Foundation

/// Masks the obvious secrets a command line can carry before any of it is
/// shown. The island and a session card show the first line of the command a
/// session is running, and the island is always on screen, also while the
/// screen is shared. Best effort, never a guarantee: values that look like
/// credentials become `•••` and the rest of the command stays readable.
///
/// Masked:
/// - a URL's password (`https://user:•••@host`, `redis://:•••@host`);
/// - the value of an `Authorization` or API-key header;
/// - a quoted secret-named key's value, with plain or backslash-escaped
///   quotes (`{"password":"•••"}`, `{'Authorization': '•••'}`);
/// - an environment-style assignment whose name has a secret word as a whole
///   part (`GITHUB_TOKEN=•••`, `PGPASSWORD=•••`; not `GIT_AUTHOR_NAME=…` or
///   `MAX_TOKENS=…`), and a form or query one (`password=•••`,
///   `?access_token=•••`);
/// - the value after a secret-named flag (`--token •••`,
///   `--admin-password=•••`, `--passphrase •••`), unless the flag is a yes/no
///   switch (`--no-password`, `--with-token`) or what follows is another flag
///   or a redirect;
/// - the password in `curl -u user:•••`, `mysql -p•••` and `sshpass -p •••`,
///   each within its own command, never across `|`, `&&` or `;`;
/// - well-known token shapes (`sk-…`, `ghp_…`, `github_pat_…`, `xoxb-…`,
///   `AKIA…`, `glpat-…`, `AIza…`) and any other run of 40 or more letters
///   and digits that mixes both.
///
/// A replacement keeps the quotes around it, so the line still reads as a
/// command. A flag named in prose (`-m "Add --token flag"`) is masked too:
/// hiding a word too many is the safe side.
public enum CommandTextRedaction {
    public static let mask = "•••"
    /// Redaction runs on at most this much of a line; the island shows far
    /// less, and the bound keeps the patterns' cost fixed.
    public static let maximumInputBytes = 2_048

    public static func redacted(_ line: String) -> String {
        var text = bounded(line)
        for rule in rules {
            text = rule.expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.template)
        }
        return maskingOpaqueRuns(in: text)
    }

    private struct Rule {
        let expression: NSRegularExpression
        let template: String
    }

    /// A value: quoted, or bare up to whitespace, a shell separator or a
    /// quote (so the quote that closes a surrounding string survives).
    private static let value = #"(?:"[^"]*"|'[^']*'|[^\s;&|'"]+)"#
    /// A secret word as one whole part of an upper-case name: `TOKEN` in
    /// `NPM_TOKEN`, `PASSWORD` in `PGPASSWORD`, never `AUTH` in `AUTHOR`.
    private static let upperSecretPart = "(?:[A-Z0-9]*(?:TOKEN|SECRET|PASSWORD|PASSWD|PASSPHRASE|APIKEY)|PASS|PWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|AUTH|CREDENTIALS?|SESSION_?KEY)"
    /// Flags that end in a secret word but take no secret (`--no-password`).
    private static let switchPrefix = "(?!no-|ask-|with-|without-|skip-|use-|prompt-|disable-|enable-|show-|hide-|require-|verify-|check-|max-|min-|num-)"

    private static let rules: [Rule] = [
        // scheme://user:password@host, scheme://:password@host
        rule(#"(\b[A-Za-z][A-Za-z0-9+.-]*://[^\s/:@]*:)[^\s/@]+(@)"#, "$1\(mask)$2"),
        // Authorization: Bearer <value>, X-Api-Key: <value>
        rule(#"(?i)(\bauthorization\s*:\s*(?:bearer\s+|basic\s+|token\s+)?)[^\s'"\\]+"#, "$1\(mask)"),
        rule(#"(?i)(\bx-(?:api|auth)-?(?:key|token)\s*:\s*)[^\s'"\\]+"#, "$1\(mask)"),
        // {"token": "value"}, {'Authorization': 'Bearer value'}, {\"password\":\"value\"}
        rule(#"(?i)(\\?["'][A-Za-z0-9_-]*(?:token|secret|password|passwd|passphrase|api[_-]?key|apikey|access[_-]?key|private[_-]?key|credentials?|authorization)[A-Za-z0-9_-]*\\?["']\s*:\s*\\?["'])[^"'\\]*(\\?["'])"#, "$1\(mask)$2"),
        // NPM_TOKEN=value, export DB_PASSWORD="value", PGPASSWORD=value
        rule(#"(\b(?:[A-Z0-9]+_)*"# + upperSecretPart + #"(?:_[A-Z0-9]+)*=)"# + value, "$1\(mask)"),
        // password=value in a form body, ?access_token=value in a URL
        rule(#"(?i)(?<![A-Za-z0-9-])((?:[a-z0-9]+_)*(?:token|secret|password|passwd|passphrase|api_?key|apikey|access_?key|private_?key|credentials?)=)"# + value, "$1\(mask)"),
        // --token value, --password=value, --admin-password value, --passphrase value
        rule(#"(?i)((?:^|\s)--?(?:"# + switchPrefix + #"[a-z0-9]+-)*(?:token|password|passwd|passphrase|pass|secret(?:-key)?|api-?key|apikey|access-?key|auth(?:-token|-key)?|client-?secret|private-?key)(?:=|\s+))(?![-<>|&])"# + value, "$1\(mask)"),
        // curl -u user:password, curl --user=user:password
        rule(#"(?i)(\bcurl\b[^\n;&|]*?\s(?:-u|--user)(?:=|\s*)['"]?[^\s:'"]+:)[^\s'"]+"#, "$1\(mask)"),
        // mysql -ppassword (attached), sshpass -p password
        rule(#"(\bmysql(?:dump|admin)?\b[^\n;&|]*?\s-p)(?=[^\s])(?:"[^"]*"|'[^']*'|[^\s'"]+)"#, "$1\(mask)"),
        rule(#"(\bsshpass\s+-p\s*)(?:"[^"]*"|'[^']*'|[^\s'"]+)"#, "$1\(mask)"),
        // Well-known token shapes.
        rule(#"\b(?:sk|pk|rk)-[A-Za-z0-9_-]{16,}"#, mask),
        rule(#"\bgh[pousr]_[A-Za-z0-9]{20,}"#, mask),
        rule(#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, mask),
        rule(#"\bxox[abprs]-[A-Za-z0-9-]{10,}"#, mask),
        rule(#"\bAKIA[0-9A-Z]{16}\b"#, mask),
        rule(#"\bglpat-[A-Za-z0-9_-]{20,}"#, mask),
        rule(#"\bAIza[0-9A-Za-z_-]{35}"#, mask),
    ]

    private static func rule(_ pattern: String, _ template: String) -> Rule {
        // The patterns are constants; a failure here is a programming error
        // the redaction tests catch on every build.
        Rule(expression: try! NSRegularExpression(pattern: pattern), template: template)
    }

    private static let opaqueRun = try! NSRegularExpression(pattern: #"[A-Za-z0-9+_=-]{40,}"#)

    /// A long run that mixes letters and digits reads as a key or a token; a
    /// long word or number alone does not.
    private static func maskingOpaqueRuns(in text: String) -> String {
        let matches = opaqueRun.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let run = result[range]
            if run.contains(where: \.isLetter) && run.contains(where: \.isNumber) {
                result.replaceSubrange(range, with: mask)
            }
        }
        return result
    }

    private static func bounded(_ line: String) -> String {
        guard line.utf8.count > maximumInputBytes else { return line }
        var result = ""
        var bytes = 0
        for character in line {
            let size = String(character).utf8.count
            if bytes + size > maximumInputBytes { break }
            result.append(character)
            bytes += size
        }
        return result
    }
}
