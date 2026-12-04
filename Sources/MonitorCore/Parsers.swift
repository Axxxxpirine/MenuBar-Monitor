import Foundation

public enum Parsers {
    /// Sortie de `ps -axo pid=,ppid=,uid=,%cpu=,rss=,args=` : cinq champs numériques, puis la ligne de commande
    /// entière (qui peut contenir des espaces).
    public static func ps(_ text: String) -> [ProcRow] {
        var rows: [ProcRow] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var rest = Substring(line)
            var fields: [Substring] = []
            for _ in 0..<5 {
                rest = rest.drop(while: { $0 == " " || $0 == "\t" })
                guard let end = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { break }
                fields.append(rest[..<end])
                rest = rest[end...]
            }
            guard fields.count == 5,
                  let pid = Int32(fields[0]), let ppid = Int32(fields[1]), let uid = UInt32(fields[2]),
                  let cpu = Double(fields[3].replacingOccurrences(of: ",", with: ".")),
                  let rss = Int(fields[4])
            else { continue }
            let args = rest.trimmingCharacters(in: .whitespaces)
            rows.append(ProcRow(pid: pid, ppid: ppid, uid: uid, cpu: cpu, rssKB: rss, args: args))
        }
        return rows
    }

    /// Sortie de `lsof -nP -iTCP -sTCP:LISTEN -F pcn` : `p<pid>`, `c<nom>`, puis des `f<fd>` / `n<adresse>:<port>`.
    /// Ports dédoublonnés (IPv4 et IPv6) et triés.
    public static func lsofListeners(_ text: String) -> [Int32: (name: String, ports: [Int])] {
        var result: [Int32: (name: String, ports: Set<Int>)] = [:]
        var current: Int32?
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let value = line.dropFirst()
            switch tag {
            case "p":
                current = Int32(value)
                if let pid = current, result[pid] == nil { result[pid] = ("", []) }
            case "c":
                if let pid = current { result[pid]?.name = String(value) }
            case "n":
                guard let pid = current, let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]) else { continue }
                result[pid]?.ports.insert(port)
            default:
                continue
            }
        }
        return result.mapValues { ($0.name, $0.ports.sorted()) }
    }

    /// Sortie de `docker ps --format '{{json .}}'` : un objet JSON par ligne.
    public static func dockerPS(_ text: String) -> [Container] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = object["ID"] as? String
            else { return nil }
            return Container(
                id: id,
                name: object["Names"] as? String ?? id,
                image: object["Image"] as? String ?? "",
                status: object["Status"] as? String ?? "",
                ports: object["Ports"] as? String ?? "")
        }
    }
}
