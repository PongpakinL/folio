class PdfBookmark {
  const PdfBookmark({
    this.id,
    required this.bookId,
    required this.pageNumber,
    required this.label,
    required this.createdAt,
  });

  final int? id;
  final String bookId;
  final int pageNumber;
  final String label;
  final int createdAt;

  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'book_id': bookId,
      'page_number': pageNumber,
      'label': label,
      'created_at': createdAt,
    };
  }

  factory PdfBookmark.fromMap(Map<String, Object?> map) {
    return PdfBookmark(
      id: map['id'] as int?,
      bookId: map['book_id'] as String,
      pageNumber: map['page_number'] as int,
      label: map['label'] as String,
      createdAt: map['created_at'] as int,
    );
  }
}
