//
//  NotesManager.swift
//  boringNotch
//
//  Created by Odin Team on 2025-01-27.
//

import Foundation
import Defaults
import SwiftUI

@MainActor
class NotesManager: ObservableObject {
    static let shared = NotesManager()
    
    @Published var notes: [Note] = []
    @Published var currentNote: String = ""
    
    private let notesKey = "persistentNotes"
    private let currentNoteKey = "currentNote"
    
    private init() {
        loadNotes()
        loadCurrentNote()
    }
    
    func addNote(_ content: String) {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        let note = Note(
            id: UUID(),
            content: content,
            createdAt: Date(),
            isCompleted: false
        )
        
        notes.insert(note, at: 0) // Add to top
        saveNotes()
    }
    
    func updateNote(_ note: Note) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index] = note
            saveNotes()
        }
    }
    
    func deleteNote(_ note: Note) {
        notes.removeAll { $0.id == note.id }
        saveNotes()
    }
    
    func toggleNoteCompletion(_ note: Note) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index].isCompleted.toggle()
            saveNotes()
        }
    }
    
    func updateCurrentNote(_ content: String) {
        currentNote = content
        saveCurrentNote()
    }
    
    func clearCompletedNotes() {
        notes.removeAll { $0.isCompleted }
        saveNotes()
    }
    
    private func loadNotes() {
        if let data = UserDefaults.standard.data(forKey: notesKey),
           let decodedNotes = try? JSONDecoder().decode([Note].self, from: data) {
            notes = decodedNotes
        }
    }
    
    private func saveNotes() {
        if let data = try? JSONEncoder().encode(notes) {
            UserDefaults.standard.set(data, forKey: notesKey)
        }
    }
    
    private func loadCurrentNote() {
        currentNote = UserDefaults.standard.string(forKey: currentNoteKey) ?? ""
    }
    
    private func saveCurrentNote() {
        UserDefaults.standard.set(currentNote, forKey: currentNoteKey)
    }
}

struct Note: Codable, Identifiable, Hashable {
    let id: UUID
    var content: String
    let createdAt: Date
    var isCompleted: Bool
    
    init(id: UUID = UUID(), content: String, createdAt: Date = Date(), isCompleted: Bool = false) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.isCompleted = isCompleted
    }
}
