import Foundation

extension RecordsQuestionsRequest {
  package static let mealLimit = 32
}

/// The question stream uses the record epoch independently of record change sequences.
public protocol RecordQuestionAPI: Sendable {
  func exchangeRecordQuestions(_ input: RecordsQuestionsRequest, accessToken: String) async throws
    -> RecordsQuestionsResponse
}

extension HTTPClient: RecordQuestionAPI {
  public func exchangeRecordQuestions(
    _ input: RecordsQuestionsRequest, accessToken: String
  ) async throws -> RecordsQuestionsResponse {
    try await json(.recordsQuestions, body: input, token: accessToken)
  }
}
