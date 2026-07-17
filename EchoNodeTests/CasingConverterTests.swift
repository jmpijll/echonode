@testable import EchoNode
import Testing

struct CasingConverterTests {
    // MARK: - From dictated (space-separated) words

    @Test func convertsSpaceSeparatedWordsToCamelCase() {
        #expect(CasingConverter.convert("user name", to: .camelCase) == "userName")
        #expect(CasingConverter.convert("get user id", to: .camelCase) == "getUserId")
    }

    @Test func convertsSpaceSeparatedWordsToSnakeCase() {
        #expect(CasingConverter.convert("user name", to: .snakeCase) == "user_name")
    }

    @Test func convertsSpaceSeparatedWordsToPascalCase() {
        #expect(CasingConverter.convert("user name", to: .pascalCase) == "UserName")
    }

    @Test func convertsSpaceSeparatedWordsToKebabCase() {
        #expect(CasingConverter.convert("user name", to: .kebabCase) == "user-name")
    }

    // MARK: - From an already-cased identifier

    @Test func reCasesAnExistingCamelCaseIdentifier() {
        #expect(CasingConverter.convert("userName", to: .snakeCase) == "user_name")
        #expect(CasingConverter.convert("userName", to: .kebabCase) == "user-name")
        #expect(CasingConverter.convert("userName", to: .pascalCase) == "UserName")
    }

    @Test func reCasesAnExistingSnakeCaseIdentifier() {
        #expect(CasingConverter.convert("user_name", to: .camelCase) == "userName")
        #expect(CasingConverter.convert("user_name", to: .pascalCase) == "UserName")
    }

    @Test func reCasesAnExistingKebabCaseIdentifier() {
        #expect(CasingConverter.convert("user-name", to: .camelCase) == "userName")
    }

    /// A leading-uppercase acronym boundary ("HTTP" → "Server") is split
    /// like any other word boundary — re-casing normalizes the acronym's
    /// own casing rather than preserving it, a documented simplification.
    @Test func splitsAnAcronymBoundary() {
        #expect(CasingConverter.convert("HTTPServer", to: .snakeCase) == "http_server")
        #expect(CasingConverter.convert("getUserID", to: .snakeCase) == "get_user_id")
    }

    // MARK: - Edge cases

    @Test func emptyInputStaysEmpty() {
        #expect(CasingConverter.convert("", to: .camelCase) == "")
    }

    @Test func singleWordIsNotCorruptedByAnyStyle() {
        #expect(CasingConverter.convert("user", to: .camelCase) == "user")
        #expect(CasingConverter.convert("user", to: .snakeCase) == "user")
        #expect(CasingConverter.convert("user", to: .pascalCase) == "User")
        #expect(CasingConverter.convert("user", to: .kebabCase) == "user")
    }

    @Test func extraWhitespaceIsCollapsedAwayLikeAnySeparator() {
        #expect(CasingConverter.convert("  user   name  ", to: .snakeCase) == "user_name")
    }
}
