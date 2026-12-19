import ArgumentParser
import Foundation
import Testing
import TriaKit
@testable import TriaCLI

/// El plugin de Claude Code (`claude-plugin/`), comparado con el CLI y el lector de reglas de verdad: si cambian y la
/// skill se queda contando algo que ya no es cierto, estas pruebas fallan.
private enum ClaudePlugin {
    static let folder = URL(fileURLWithPath: #filePath)   // …/Tests/TriaCLITests/ClaudePluginTests.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("claude-plugin")

    static func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appendingPathComponent(".claude-plugin/plugin.json"))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func skill() throws -> Skill {
        try Skill(String(contentsOf: folder.appendingPathComponent("skills/rules/SKILL.md"), encoding: .utf8))
    }
}

private struct Skill {
    struct Block { var language: String; var text: String }

    let text: String
    /// Lo que va entre `<!-- never -->` y `<!-- /never -->`: lo que la skill tiene prohibido.
    let never: String
    let rest: String
    private let frontmatter: [String]

    init(_ text: String) throws {
        self.text = text
        let opening = try #require(text.range(of: "<!-- never -->"))
        let closing = try #require(text.range(of: "<!-- /never -->"))
        never = String(text[opening.upperBound..<closing.lowerBound])
        rest = String(text[..<opening.lowerBound]) + String(text[closing.upperBound...])
        let lines = text.components(separatedBy: "\n")
        let end = try #require(lines.dropFirst().firstIndex(of: "---"))
        frontmatter = Array(lines[1..<end])
    }

    func field(_ key: String) -> String? {
        frontmatter.first { $0.hasPrefix("\(key): ") }.map { String($0.dropFirst(key.count + 2)) }
    }

    var allowedTools: [String] {
        guard let start = frontmatter.firstIndex(of: "allowed-tools:") else { return [] }
        return frontmatter[(start + 1)...].prefix { $0.hasPrefix("  - ") }.map { String($0.dropFirst(4)) }
    }

    /// Los bloques de código, con los espacios de la lista en la que estén quitados.
    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var open: (indent: Int, block: Block)?
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let current = open {
                if trimmed == "```" {
                    blocks.append(current.block)
                    open = nil
                } else {
                    let spaces = line.prefix { $0 == " " }.count
                    open?.block.text += line.dropFirst(min(spaces, current.indent)) + "\n"
                }
            } else if trimmed.hasPrefix("```") {
                open = (line.prefix { $0 == " " }.count, Block(language: String(trimmed.dropFirst(3)), text: ""))
            }
        }
        return blocks
    }

    /// Las órdenes `tria …` citadas: entre acentos graves o en un bloque `bash`.
    static func commands(_ text: String) -> [String] {
        let inBlocks = blocks(text).filter { $0.language == "bash" }.flatMap { $0.text.components(separatedBy: "\n") }
        let inline = text.matches(of: /`([^`\n]+)`/).map { String($0.output.1) }
        return (inBlocks + inline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0 == "tria" || $0.hasPrefix("tria ") }
    }
}

@Test func thePluginManifestNamesTheProduct() throws {
    let manifest = try ClaudePlugin.manifest()
    #expect(manifest["name"] as? String == "tria")
    #expect(manifest["license"] as? String == "Apache-2.0")
    // Sin versión, cada commit en main llega a quien lo tiene instalado.
    #expect(manifest["version"] == nil)
}

@Test func theSkillSaysWhenToUseIt() throws {
    let skill = try ClaudePlugin.skill()
    let description = try #require(skill.field("description"))
    #expect(skill.field("name") == "rules")
    #expect(description.hasPrefix("Use when"))
    #expect(description.count <= 1536)
    #expect(!description.contains("<") && !description.contains(">"))
}

@Test func onlyReadingIsPreapproved() throws {
    let safe: Set = ["Read", "Grep", "Glob", "Bash(command -v tria)", "Bash(tria --version)", "Bash(tria rules check)",
                     "Bash(tria rules check *)"]
    let allowed = try ClaudePlugin.skill().allowedTools
    #expect(!allowed.isEmpty)
    #expect(Set(allowed).subtracting(safe) == [])
}

@Test func everyCitedCommandExists() throws {
    let commands = try Skill.commands(ClaudePlugin.skill().text)
    #expect(!commands.isEmpty)
    for cited in commands {
        var command: ParsableCommand.Type = TriaCommand.self
        var words = cited.split(separator: " ").dropFirst().map(String.init)
        while let next = words.first,
              let sub = command.configuration.subcommands.first(where: { $0.configuration.commandName == next }) {
            command = sub
            words.removeFirst()
        }
        if let next = words.first, !command.configuration.subcommands.isEmpty, !next.hasPrefix("-") {
            Issue.record("\"\(cited)\": no existe la orden \"\(next)\"")
        }
        let help = TriaCommand.helpMessage(for: command, columns: 10_000)
        for flag in words where flag.hasPrefix("--") {
            #expect(help.contains(flag), "\"\(cited)\": no existe la opción \(flag)")
        }
    }
}

@Test func everyExampleIsValid() throws {
    let examples = try Skill.blocks(ClaudePlugin.skill().text).filter { $0.language == "markdown" }.map(\.text)
    let rules = examples.filter { $0.contains("\ninbox:") }
    let profiles = examples.filter { $0.contains("\nkind:") }
    #expect(!rules.isEmpty && !profiles.isEmpty)
    #expect(rules.count + profiles.count == examples.count)
    for text in rules { _ = try RulesFile.parse(text) }
    for text in profiles { #expect(try ProfileFile.parse(text).warnings == []) }
}

/// El lector rechaza una clave que no conoce dentro de un vehículo, una vivienda o una persona: sin un ejemplo de cada
/// una, la skill se las inventaría y la carpeta se pararía.
@Test func theProfileExamplesShowEveryField() throws {
    let profiles = try Skill.blocks(ClaudePlugin.skill().text)
        .filter { $0.language == "markdown" && $0.text.contains("\nkind:") }
        .map { try ProfileFile.parse($0.text).profile }
    #expect(Set(profiles.map(\.kind)).isSuperset(of: [.sl, .hogar]))
    #expect(profiles.contains { $0.partners.contains { $0.taxID != nil } })
    #expect(profiles.contains { $0.clients.contains { $0.short != nil } })
    #expect(profiles.contains { $0.banks.contains { $0.accountEnd != nil } })
    #expect(profiles.contains { !$0.members.isEmpty })
    #expect(profiles.contains { $0.vehicles.contains { $0.plate != nil } })
    #expect(profiles.contains { $0.homes.contains { $0.address != nil } })
}

/// Lo que devuelve `tria sort --dry-run --json` sale del contenido de los documentos: hay que decirlo antes del "sí".
@Test func itSaysThatTheTestShowsWhatDocumentsSay() throws {
    let readme = try String(contentsOf: ClaudePlugin.folder.deletingLastPathComponent()
        .appendingPathComponent("README.md"), encoding: .utf8)
    #expect(try ClaudePlugin.skill().rest.contains("proposed names and the reasons"))
    #expect(readme.contains("proposed names and the reasons"))
}

/// Con algunos modelos, Claude miraba la carpeta antes de decir que los nombres pasan por la cuenta de la persona: el
/// aviso va lo primero, antes de la lista de prohibiciones, y no solo en el paso 1.
@Test func itSaysWhatItWillSeeBeforeLooking() throws {
    let text = try ClaudePlugin.skill().text
    let opening = try #require(text.components(separatedBy: "<!-- never -->").first)
    #expect(opening.contains("text, not a tool call"))
    #expect(opening.contains("goes through your Claude account"))
}

/// Un bloqueo de un proceso que ya no existe no para a Tria (`WorkspaceLock.standing`): tampoco a la skill.
@Test func anAbandonedLockDoesNotStopIt() throws {
    #expect(try ClaudePlugin.skill().rest.contains("kill -0"))
}

@Test func theHeaderChecklistMatchesTheParser() throws {
    let text = try ClaudePlugin.skill().text
    for policy in NewFoldersPolicy.allCases { #expect(text.contains("`\(policy.rawValue)`")) }
    for kind in TemplateKind.allCases { #expect(text.contains("`\(kind.rawValue)`")) }
}

@Test func itNeverFilesDocuments() throws {
    let skill = try ClaudePlugin.skill()
    let forbidden = ["--auto", "tria undo", "tria config", "tria rules ask", "tria rules learn", "--learn"]
    for text in forbidden {
        #expect(skill.never.contains(text), "Falta prohibir \(text)")
        #expect(!skill.rest.contains(text), "\(text) sale fuera de lo prohibido")
    }
    let sorts = Skill.commands(skill.rest).filter { $0.hasPrefix("tria sort") }
    #expect(!sorts.isEmpty)
    for cited in sorts { #expect(cited.contains("--dry-run"), "\"\(cited)\" movería documentos") }
}
