import XCTest

/// Pay → UPI (Arpit, 2026-12-13): the links the keyboard hands to GPay,
/// PhonePe, Paytm or any UPI app. UpiLinkTest.kt pins Android's twin.
final class UpiLinkTests: XCTestCase {

    func testValidIDs() {
        for ok in ["arpit@okaxis", "a.b-c_9@ybl", "shop123@paytm", "name@upi"] {
            XCTAssertTrue(UpiLink.isValidID(ok), ok)
        }
        for bad in ["", "arpit", "@okaxis", "a@", "a@1bank", "a b@okaxis", "arpit@okaxis.com", "x@y"] {
            XCTAssertFalse(UpiLink.isValidID(bad), bad)
        }
    }

    func testAmountIsRupeesWithTwoDecimals() {
        XCTAssertEqual(UpiLink.amount("250"), "250.00")
        XCTAssertEqual(UpiLink.amount("₹1,250.5"), "1250.50")
        XCTAssertNil(UpiLink.amount("0"))
        XCTAssertNil(UpiLink.amount("-5"))
        XCTAssertNil(UpiLink.amount("abc"))
    }

    func testLinksForEachApp() {
        XCTAssertEqual(UpiLink.url(.gpay, id: "arpit@okaxis", name: "Arpit S", amount: "250", note: "Dinner & drinks")?.absoluteString,
                       "gpay://upi/pay?pa=arpit@okaxis&pn=Arpit%20S&am=250.00&cu=INR&tn=Dinner%20%26%20drinks")
        XCTAssertEqual(UpiLink.url(.phonepe, id: "a@ybl")?.absoluteString, "phonepe://pay?pa=a@ybl&pn=a&cu=INR")
        XCTAssertEqual(UpiLink.url(.paytm, id: "a@ybl", amount: "10")?.absoluteString, "paytmmp://pay?pa=a@ybl&pn=a&am=10.00&cu=INR")
        XCTAssertEqual(UpiLink.url(nil, id: "a@ybl", amount: "nope")?.absoluteString, "upi://pay?pa=a@ybl&pn=a&cu=INR",
                       "an amount that isn't one is left out, the app asks")
    }

    /// NPCI's linking spec makes pn mandatory: with no name typed, the ID's
    /// own name part goes as the payee name.
    func testPayeeNameIsAlwaysSent() {
        XCTAssertEqual(UpiLink.payeeName(nil, id: "mom@okaxis"), "mom")
        XCTAssertEqual(UpiLink.payeeName("  ", id: "9876543210@ybl"), "9876543210")
        XCTAssertEqual(UpiLink.payeeName("Mom", id: "mom@okaxis"), "Mom")
        for app in [UpiLink.App.gpay, .phonepe, .paytm] as [UpiLink.App?] + [nil] {
            XCTAssertTrue(UpiLink.url(app, id: "mom@okaxis")!.absoluteString.contains("&pn=mom&"), "\(String(describing: app))")
        }
    }

    /// GPay opens with Google's gpay:// first, then its older tez:// when
    /// that opens nothing; the others have one scheme; Other app is upi://.
    func testEveryLinkToTryInOrder() {
        XCTAssertEqual(UpiLink.urls(.gpay, id: "a@ybl").map { $0.absoluteString },
                       ["gpay://upi/pay?pa=a@ybl&pn=a&cu=INR", "tez://upi/pay?pa=a@ybl&pn=a&cu=INR"])
        XCTAssertEqual(UpiLink.urls(.phonepe, id: "a@ybl").count, 1)
        XCTAssertEqual(UpiLink.urls(nil, id: "a@ybl").map { $0.absoluteString }, ["upi://pay?pa=a@ybl&pn=a&cu=INR"])
    }
}
