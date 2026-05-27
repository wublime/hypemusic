import SwiftUI

/// Threaded comments for a review: post, reply, edit, and delete own comments.
struct ReviewCommentsSheet: View {
    let review: ReviewPost
    var onCommentCountChange: (Int) -> Void

    @EnvironmentObject private var auth: AuthManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var comments: [ReviewCommentDTO] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var draft = ""
    @State private var isSending = false
    @State private var replyParent: ReviewCommentDTO?
    @State private var editingComment: ReviewCommentDTO?
    @State private var editDraft = ""
    @State private var commentPendingDelete: ReviewCommentDTO?

    private var threads: [CommentThread] {
        CommentThread.build(from: comments)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if isLoading {
                    ProgressView()
                        .tint(palette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    Text(loadError)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if comments.isEmpty {
                    Text("No comments yet. Start the conversation.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            ForEach(threads) { thread in
                                commentBlock(thread.comment, isReply: false)
                                ForEach(thread.replies) { reply in
                                    commentBlock(reply, isReply: true)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }

                composeBar
            }
            .background(palette.background(for: colorScheme))
            .navigationTitle(review.isSongReview ? "Song · Comments" : "Album · Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await loadComments() }
            .confirmationDialog(
                "Delete this comment?",
                isPresented: Binding(
                    get: { commentPendingDelete != nil },
                    set: { if !$0 { commentPendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let comment = commentPendingDelete {
                        Task { await deleteComment(comment) }
                    }
                    commentPendingDelete = nil
                }
                Button("Cancel", role: .cancel) { commentPendingDelete = nil }
            }
            .sheet(item: $editingComment) { comment in
                editCommentSheet(comment)
            }
        }
    }

    @ViewBuilder
    private func commentBlock(_ comment: ReviewCommentDTO, isReply: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if isReply {
                    Color.clear.frame(width: 20)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayUsername(comment.username))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                    Text(comment.body)
                        .font(.system(size: 14))
                        .foregroundColor(palette.primaryText(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                if isReply { Spacer().frame(width: 20) }
                if !isReply {
                    Button("Reply") {
                        replyParent = comment
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.accent)
                }
                if comment.is_own {
                    Button("Edit") { editingComment = comment }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                    Button("Delete") { commentPendingDelete = comment }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.red.opacity(0.9))
                }
            }
        }
        .padding(12)
        .background(palette.card(for: colorScheme))
        .cornerRadius(10)
    }

    private var composeBar: some View {
        VStack(spacing: 8) {
            if let parent = replyParent {
                HStack {
                    Text("Replying to \(displayUsername(parent.username))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.secondaryText(for: colorScheme))
                    Spacer()
                    Button("Cancel") { replyParent = nil }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(palette.accent)
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                TextField(composePlaceholder, text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(size: 15))
                    .padding(10)
                    .background(palette.card(for: colorScheme))
                    .cornerRadius(10)

                Button {
                    Task { await sendComment() }
                } label: {
                    if isSending {
                        ProgressView().tint(.black).scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28))
                            .foregroundColor(palette.accent)
                    }
                }
                .disabled(isSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(palette.tabBarSurface(for: colorScheme))
    }

    private var composePlaceholder: String {
        replyParent == nil ? "Add a comment…" : "Write a reply…"
    }

    private func editCommentSheet(_ comment: ReviewCommentDTO) -> some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("Comment", text: $editDraft, axis: .vertical)
                    .lineLimit(3...8)
                    .font(.system(size: 15))
                    .padding(12)
                    .background(palette.card(for: colorScheme))
                    .cornerRadius(10)
                    .padding(.horizontal, 16)
                Spacer()
            }
            .padding(.top, 16)
            .background(palette.background(for: colorScheme))
            .navigationTitle("Edit comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editingComment = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await saveEdit(comment) }
                    }
                    .disabled(editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { editDraft = comment.body }
        }
        .presentationDetents([.medium])
    }

    private func displayUsername(_ raw: String?) -> String {
        guard let name = raw, !name.isEmpty else { return "@listener" }
        return name.hasPrefix("@") ? name : "@\(name)"
    }

    private func loadComments() async {
        guard let token = auth.accessToken else {
            loadError = "Sign in to view comments."
            isLoading = false
            return
        }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            comments = try await API.shared.fetchReviewComments(token: token, reviewId: Int(review.id) ?? 0)
            onCommentCountChange(comments.count)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "Could not load comments."
        }
    }

    private func sendComment() async {
        guard let token = auth.accessToken,
              let reviewId = Int(review.id) else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        do {
            let created = try await API.shared.createReviewComment(
                token: token,
                reviewId: reviewId,
                body: text,
                parentId: replyParent?.id
            )
            comments.append(created)
            comments.sort { $0.created_at < $1.created_at }
            draft = ""
            replyParent = nil
            onCommentCountChange(comments.count)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "Could not post comment."
        }
    }

    private func saveEdit(_ comment: ReviewCommentDTO) async {
        guard let token = auth.accessToken else { return }
        let text = editDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            let updated = try await API.shared.updateReviewComment(
                token: token,
                commentId: comment.id,
                body: text
            )
            if let idx = comments.firstIndex(where: { $0.id == comment.id }) {
                comments[idx] = updated
            }
            editingComment = nil
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "Could not save comment."
        }
    }

    private func deleteComment(_ comment: ReviewCommentDTO) async {
        guard let token = auth.accessToken else { return }
        do {
            try await API.shared.deleteReviewComment(token: token, commentId: comment.id)
            let removedIds = Set([comment.id] + comments.filter { $0.parent_id == comment.id }.map(\.id))
            comments.removeAll { removedIds.contains($0.id) }
            onCommentCountChange(comments.count)
        } catch {
            loadError = (error as? LocalizedError)?.errorDescription ?? "Could not delete comment."
        }
    }
}

private struct CommentThread: Identifiable {
    let id: Int
    let comment: ReviewCommentDTO
    let replies: [ReviewCommentDTO]

    static func build(from flat: [ReviewCommentDTO]) -> [CommentThread] {
        let tops = flat.filter { $0.parent_id == nil }
        return tops.map { top in
            CommentThread(
                id: top.id,
                comment: top,
                replies: flat.filter { $0.parent_id == top.id }
            )
        }
    }
}
