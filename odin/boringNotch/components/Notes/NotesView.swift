//
//  NotesView.swift
//  boringNotch
//
//  Created by Odin Team on 2025-01-27.
//

import SwiftUI
import Defaults

struct NotesView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var notesManager = NotesManager.shared
    @State private var newNoteText = ""
    @State private var isEditing = false
    @FocusState private var isTextFieldFocused: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            // Header with title and add button
            HStack {
                Text("Notes")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                
                Spacer()
                
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isEditing.toggle()
                        if isEditing {
                            isTextFieldFocused = true
                        }
                    }
                }) {
                    Image(systemName: isEditing ? "xmark" : "plus")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.accentColor.opacity(0.2))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            
            if isEditing {
                // Add new note input
                VStack(spacing: 8) {
                    TextField("Add a note...", text: $newNoteText, axis: .vertical)
                        .focused($isTextFieldFocused)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.callout)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(8)
                        .lineLimit(1...4)
                        .onSubmit {
                            addNote()
                        }
                    
                    HStack {
                        Button("Cancel") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isEditing = false
                                newNoteText = ""
                                isTextFieldFocused = false
                            }
                        }
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                        
                        Spacer()
                        
                        Button("Add") {
                            addNote()
                        }
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color.accentColor)
                        .cornerRadius(6)
                        .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            
            // Notes list
            if notesManager.notes.isEmpty {
                EmptyNotesView()
            } else {
                NotesListView()
            }
        }
        .listRowBackground(Color.clear)
        .frame(height: 120)
        .onAppear {
            // Load current note if available
            if !notesManager.currentNote.isEmpty {
                newNoteText = notesManager.currentNote
            }
        }
    }
    
    private func addNote() {
        let trimmedText = newNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        
        notesManager.addNote(trimmedText)
        newNoteText = ""
        
        withAnimation(.easeInOut(duration: 0.2)) {
            isEditing = false
            isTextFieldFocused = false
        }
    }
}

struct EmptyNotesView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "note.text")
                .font(.title2)
                .foregroundColor(Color(white: 0.65))
            
            Text("No notes yet")
                .font(.subheadline)
                .foregroundColor(.white)
            
            Text("Tap + to add your first note")
                .font(.caption)
                .foregroundColor(Color(white: 0.65))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NotesListView: View {
    @ObservedObject private var notesManager = NotesManager.shared
    @Default(.hideCompletedNotes) var hideCompletedNotes
    
    private var filteredNotes: [Note] {
        let notes = notesManager.notes
        if hideCompletedNotes {
            return Array(notes.filter { !$0.isCompleted }.prefix(5))
        } else {
            return Array(notes.prefix(5))
        }
    }
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 6) {
                ForEach(filteredNotes) { note in
                    NoteRowView(note: note)
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
        .background(Color.clear)
    }
}

struct NoteRowView: View {
    @ObservedObject private var notesManager = NotesManager.shared
    let note: Note
    @State private var isHovered = false
    
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            // Completion toggle
            Button(action: {
                notesManager.toggleNoteCompletion(note)
            }) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                        .frame(width: 16, height: 16)
                    
                    if note.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.accentColor)
                    }
                }
            }
            .buttonStyle(PlainButtonStyle())
            .opacity(isHovered ? 1.0 : 0.7)
            
            // Note content
            VStack(alignment: .leading, spacing: 2) {
                Text(note.content)
                    .font(.callout)
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .strikethrough(note.isCompleted)
                    .opacity(note.isCompleted ? 0.6 : 1.0)
                
                Text(note.createdAt, style: .relative)
                    .font(.caption2)
                    .foregroundColor(Color(white: 0.5))
            }
            
            Spacer(minLength: 0)
            
            // Delete button (only show on hover)
            if isHovered {
                Button(action: {
                    notesManager.deleteNote(note)
                }) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(PlainButtonStyle())
                .transition(.opacity.combined(with: .scale))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovered ? Color.white.opacity(0.05) : Color.clear)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }
}

#Preview {
    NotesView()
        .frame(width: 215, height: 130)
        .background(.black)
        .environmentObject(BoringViewModel())
}
