import XCTest
import CoreImage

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

    /// A copied UPI ID or QR link is a payment (13 Dec: "copying qr or upi
    /// id shud also show pay strip"); an email or a sentence is not.
    func testCopiedPayments() {
        XCTAssertEqual(UpiLink.parse(" mom@okaxis\n"), UpiLink.Payment(id: "mom@okaxis"))
        XCTAssertEqual(UpiLink.parse("upi://pay?pa=shop@ybl&pn=Chai%20Point&am=250&cu=INR&tn=2+chai"),
                       UpiLink.Payment(id: "shop@ybl", name: "Chai Point", amount: "250.00", note: "2 chai"))
        XCTAssertEqual(UpiLink.parse("UPI://PAY?PA=a@ybl&AM=10&CU=USD")?.amount, nil, "another currency's amount is dropped")
        XCTAssertNil(UpiLink.parse("arpit@gmail.com"))
        XCTAssertNil(UpiLink.parse("mail mom@okaxis"))
        XCTAssertNil(UpiLink.parse("upi://pay?pn=NoID"))
        XCTAssertNil(UpiLink.parse("upi://mandate?pa=a@ybl"))
    }

    func testChipSaysWhoAndHowMuch() {
        XCTAssertEqual(UpiLink.chipLabel(.init(id: "mom@okaxis")), "Pay mom@okaxis")
        XCTAssertEqual(UpiLink.chipLabel(.init(id: "a@ybl", amount: "125000.00")), "Pay a@ybl · ₹1,25,000")
        XCTAssertEqual(UpiLink.chipLabel(.init(id: "a@ybl", amount: "49.50")), "Pay a@ybl · ₹49.50")
    }

    /// Only the apps the Glyf app found, the person's pick first
    /// (13 Dec: "showing all is bad").
    func testOnlyInstalledAppsShow() {
        XCTAssertNil(UpiLink.shownApps(installed: nil, preferred: nil), "not looked yet")
        XCTAssertEqual(UpiLink.shownApps(installed: [], preferred: "gpay"), [])
        XCTAssertEqual(UpiLink.shownApps(installed: ["paytm", "gpay"], preferred: nil), [.gpay, .paytm])
        XCTAssertEqual(UpiLink.shownApps(installed: ["paytm", "gpay", "phonepe"], preferred: "paytm"), [.paytm, .gpay, .phonepe])
        XCTAssertEqual(UpiLink.shownApps(installed: ["gpay"], preferred: "phonepe"), [.gpay], "a pick that isn't installed is ignored")
    }

    /// A QR picture holding a upi:// link reads as that payment.
    func testQRPictureIsRead() throws {
        let link = "upi://pay?pa=shop@ybl&pn=Shop&am=99&cu=INR"
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(link.utf8), forKey: "inputMessage")
        let qr = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        // A white margin, as a screenshot of a QR has.
        let framed = qr.composited(over: CIImage(color: .white).cropped(to: qr.extent.insetBy(dx: -40, dy: -40)))
        let ctx = CIContext()
        let cg = try XCTUnwrap(ctx.createCGImage(framed, from: framed.extent))
        XCTAssertEqual(UpiLink.qrPayment(in: CIImage(cgImage: cg))?.id, "shop@ybl")
        XCTAssertEqual(UpiLink.qrPayment(in: CIImage(cgImage: cg))?.amount, "99.00")
    }
}
