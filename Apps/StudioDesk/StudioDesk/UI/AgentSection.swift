//
//  AgentSection.swift
//  StudioDesk
//
//  Settings: let an AI agent on your Mac control StudioDesk over MCP.
//

import SwiftUI
import UIKit

struct AgentSection: View {
    @Bindable var agent: StudioAgent

    var body: some View {
        Section {
            Toggle("Allow AI Agents", isOn: $agent.isEnabled)
                .accessibilityIdentifier("agentToggle")
            if agent.isEnabled {
                switch agent.state {
                case .listening:
                    if let command = agent.claudeCommand {
                        LabeledContent("Address", value: agent.url ?? "")
                            .textSelection(.enabled)
                        Button("Copy Claude Code Command", systemImage: "doc.on.doc") { UIPasteboard.general.string = command }
                            .accessibilityIdentifier("copyAgentCommand")
                        Button("Copy Token", systemImage: "key") { UIPasteboard.general.string = agent.token }
                    } else {
                        Label("Connect the iPad to Wi-Fi so your Mac can reach it.", systemImage: "wifi.exclamationmark")
                            .foregroundStyle(.orange)
                    }
                    if let client = agent.client {
                        Label("Connected: \(client)" + (agent.lastAction.map { ", last: \($0)" } ?? ""), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                case .starting:
                    Text("Starting…").foregroundStyle(.secondary)
                case let .failed(message):
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                case .off:
                    EmptyView()
                }
                Button("New Token", role: .destructive) { agent.newToken() }
            }
        } header: {
            Text("AI Agents (MCP)")
        } footer: {
            Text("An agent on your Mac, like Claude Code, can switch scenes, go live, end the stream, mute audio, read chat and see the program. It only works on your local network and only with this token. Make a new token to lock out every agent.")
        }
    }
}
