//
//  PrivacyPolicyView.swift
//  boringNotch
//
//  Created by Claude Code on 08/23/24.
//

import SwiftUI

struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Privacy Policy")
                    .font(.headline)
                    .fontWeight(.semibold)
                
                Spacer()
                
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.plain)
            }
            .padding()
            .background(Color(NSColor.controlBackgroundColor))
            
            Divider()
            
            // Content
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Odin Terms of Use Disclaimer")
                        .font(.title2)
                        .fontWeight(.semibold)
                        .padding(.bottom, 8)
                    
                    Text("By accessing or using this application (\"Odin\"), you, the user, agree to the following:")
                        .font(.body)
                        .padding(.bottom, 12)
                    
                    VStack(alignment: .leading, spacing: 12) {
                        Text("1. Independent Responsibility: You acknowledge that your use of Odin is solely at your own discretion and risk. You are entirely responsible for ensuring that your use complies with the Bellarmine Student Handbook and all applicable academic integrity policies.")
                            .font(.body)
                        
                        Text("2. Prohibited Use: You agree not to use Odin for any purpose that violates academic integrity standards, including but not limited to cheating, plagiarism, or any form of academic dishonesty.")
                            .font(.body)
                        
                        Text("3. Consequences of Misuse: You understand that any misuse of Odin in violation of school rules may result in disciplinary action against you by Bellarmine. Such consequences apply only to the individual user and not to the developers, maintainers, or contributors of Odin.")
                            .font(.body)
                        
                        VStack(alignment: .leading, spacing: 8) {
                            Text("4. No Developer Liability: The developers and maintainers of Odin are not responsible or liable for:")
                                .font(.body)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("• Any misuse of this application by users.")
                                    .font(.body)
                                    .padding(.leading, 16)
                                Text("• Any disciplinary, academic, or personal consequences arising from misuse.")
                                    .font(.body)
                                    .padding(.leading, 16)
                                Text("• Any interpretations, assumptions, or applications of information obtained through Odin.")
                                    .font(.body)
                                    .padding(.leading, 16)
                            }
                        }
                        
                        Text("5. No Endorsement: The existence of Odin does not imply endorsement, authorization, or involvement by Bellarmine or any of its staff. Odin is provided independently and is not affiliated with or sanctioned by the school.")
                            .font(.body)
                        
                        Text("6. Disclaimer of Responsibility: By using Odin, you release the developers and maintainers from any responsibility, obligation, or liability connected to your actions.")
                            .font(.body)
                    }
                    .padding(.bottom, 24)
                    
                    Text("Last updated: \(Date().formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding()
            }
        }
        .frame(width: 400, height: 500)
    }
}

#Preview {
    PrivacyPolicyView()
}