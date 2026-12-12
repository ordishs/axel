import Compression
import Foundation

public enum Hex {
    public static func literal(_ data: Data) -> String {
        "X'" + data.map { String(format: "%02x", $0) }.joined() + "'"
    }
}

public enum MessagesFixture {
    public static func typedstream(_ text: String) -> Data {
        var bytes: [UInt8] = [0x04, 0x0B] + Array("streamtyped".utf8) + [0x81, 0xE8, 0x03, 0x84, 0x01, 0x40, 0x84, 0x84, 0x84]

        bytes += Array("NSAttributedString".utf8) + [0x00, 0x84, 0x84]
        bytes += Array("NSObject".utf8) + [0x00, 0x85, 0x92, 0x84, 0x84, 0x84]
        bytes += Array("NSString".utf8)
        bytes += [0x01, 0x94, 0x84, 0x01, 0x2B]

        let utf8 = Array(text.utf8)

        if utf8.count < 0x80 {
            bytes.append(UInt8(utf8.count))
        } else {
            bytes += [0x81, UInt8(utf8.count & 0xFF), UInt8(utf8.count >> 8)]
        }

        bytes += utf8 + [0x86, 0x84, 0x02]

        return Data(bytes)
    }

    public static func make(now: Date) throws -> String {
        func raw(_ offset: Double) -> Int64 {
            Int64((now.timeIntervalSinceReferenceDate + offset) * 1_000_000_000)
        }

        return try SQLiteFixture.make([
            "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT)",
            "CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, display_name TEXT, service_name TEXT)",
            "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, date INTEGER, is_from_me INTEGER, handle_id INTEGER, text TEXT, attributedBody BLOB, cache_has_attachments INTEGER DEFAULT 0)",
            "CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER)",
            "INSERT INTO handle VALUES (1, '+447700900001'), (2, 'friend@example.com')",
            "INSERT INTO chat VALUES (1, '+447700900001', NULL, 'iMessage'), (2, 'chat123', 'Family', 'iMessage')",
            "INSERT INTO message VALUES (1, \(raw(-3600)), 0, 1, 'plain text old', NULL, 0)",
            "INSERT INTO message VALUES (2, \(raw(-60)), 1, 1, 'sent by me', NULL, 0)",
            "INSERT INTO message VALUES (3, \(raw(-30)), 0, 2, NULL, \(Hex.literal(typedstream("decoded from blob"))), 0)",
            "INSERT INTO message VALUES (4, \(raw(-200_000)), 0, 1, 'too old', NULL, 0)",
            "INSERT INTO message VALUES (5, \(raw(-10)), 0, 2, NULL, NULL, 1)",
            "INSERT INTO chat_message_join VALUES (1, 1), (1, 2), (2, 3), (1, 4), (2, 5)",
        ])
    }
}

public enum WhatsAppFixture {
    public static func make(now: Date) throws -> String {
        func raw(_ offset: Double) -> Double {
            now.timeIntervalSinceReferenceDate + offset
        }

        return try SQLiteFixture.make([
            "CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZSESSIONTYPE INTEGER, ZCONTACTJID TEXT, ZPARTNERNAME TEXT, ZLASTMESSAGEDATE REAL, ZUNREADCOUNT INTEGER, ZARCHIVED INTEGER)",
            "CREATE TABLE ZWAGROUPMEMBER (Z_PK INTEGER PRIMARY KEY, ZMEMBERJID TEXT, ZCONTACTNAME TEXT)",
            "CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZCHATSESSION INTEGER, ZGROUPMEMBER INTEGER, ZISFROMME INTEGER, ZMESSAGETYPE INTEGER, ZMESSAGEDATE REAL, ZFROMJID TEXT, ZPUSHNAME TEXT, ZTEXT TEXT)",
            "INSERT INTO ZWACHATSESSION VALUES (1, 0, '111@s.whatsapp.net', 'Ann Direct', \(raw(-10)), 0, 0), (2, 1, '222@g.us', 'Climbing Group', \(raw(-20)), 0, 0), (3, 3, 'status@broadcast', 'Status', \(raw(-5)), 0, 0)",
            "INSERT INTO ZWAGROUPMEMBER VALUES (1, '444@lid', 'Bea Member'), (2, '555@lid', NULL)",
            """
            INSERT INTO ZWAMESSAGE VALUES
              (1, 1, NULL, 0, 0, \(raw(-100)), '111@s.whatsapp.net', 'Ann', 'direct hello'),
              (2, 1, NULL, 1, 0, \(raw(-90)), NULL, NULL, 'my reply'),
              (3, 2, 1, 0, 0, \(raw(-80)), '222@g.us', 'bea push', 'group from named member'),
              (4, 2, 2, 0, 0, \(raw(-70)), '222@g.us', 'Push Only', 'group from push name'),
              (5, 1, NULL, 0, 3, \(raw(-60)), '111@s.whatsapp.net', 'Ann', NULL),
              (6, 1, NULL, 0, 6, \(raw(-50)), '111@s.whatsapp.net', 'Ann', 'system event'),
              (7, 3, NULL, 0, 0, \(raw(-40)), 'status@broadcast', 'X', 'status post'),
              (8, 1, NULL, 0, 0, \(raw(-200_000)), '111@s.whatsapp.net', 'Ann', 'too old')
            """,
        ])
    }
}

public enum NotesFixture {
    static func varint(_ value: Int) -> [UInt8] {
        var number = value
        var out: [UInt8] = []

        repeat {
            var byte = UInt8(number & 0x7F)

            number >>= 7

            if number > 0 { byte |= 0x80 }

            out.append(byte)
        } while number > 0

        return out
    }

    static func lengthDelimited(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
        varint(field << 3 | 2) + varint(payload.count) + payload
    }

    public static func gzip(note text: String) -> Data {
        let note = [0x08, 0x00] + lengthDelimited(2, Array(text.utf8))
        let document = [0x08, 0x00] + lengthDelimited(3, note)
        let raw = [0x08, 0x00] + lengthDelimited(2, document)
        var packed = [UInt8](repeating: 0, count: raw.count + raw.count / 2 + 1024)
        let size = compression_encode_buffer(&packed, packed.count, raw, raw.count, nil, COMPRESSION_ZLIB)

        return Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0xFF] + packed[0..<size] + [UInt8](repeating: 0, count: 8))
    }

    public static func make(now: Date) throws -> String {
        func raw(_ offset: Double) -> Double {
            now.timeIntervalSinceReferenceDate + offset
        }

        func blob(_ text: String) -> String {
            Hex.literal(gzip(note: text))
        }

        let long = String(repeating: "filler words here. ", count: 30) + "the secret passphrase is in the middle. " + String(repeating: "more filler text. ", count: 30)

        return try SQLiteFixture.make([
            "CREATE TABLE ZICCLOUDSYNCINGOBJECT (Z_PK INTEGER PRIMARY KEY, ZIDENTIFIER TEXT, ZTITLE1 TEXT, ZTITLE2 TEXT, ZFOLDER INTEGER, ZNOTEDATA INTEGER, ZISPASSWORDPROTECTED INTEGER, ZMARKEDFORDELETION INTEGER, ZFOLDERTYPE INTEGER, ZCREATIONDATE1 REAL, ZMODIFICATIONDATE1 REAL)",
            "CREATE TABLE ZICNOTEDATA (Z_PK INTEGER PRIMARY KEY, ZNOTE INTEGER, ZDATA BLOB)",
            "INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_PK, ZTITLE2, ZFOLDERTYPE) VALUES (10, 'Notes', 0), (11, 'Work', 0), (12, 'Recently Deleted', 1)",
            """
            INSERT INTO ZICCLOUDSYNCINGOBJECT (Z_PK, ZIDENTIFIER, ZTITLE1, ZFOLDER, ZNOTEDATA, ZISPASSWORDPROTECTED, ZMARKEDFORDELETION, ZCREATIONDATE1, ZMODIFICATIONDATE1) VALUES
              (1, 'N1', 'Shopping list', 10, 1, 0, 0, \(raw(-9000)), \(raw(-100))),
              (2, 'N2', 'Project plan', 11, 2, 0, 0, \(raw(-9000)), \(raw(-200))),
              (3, 'N3', 'Locked shopping', 10, 3, 1, 0, \(raw(-9000)), \(raw(-50))),
              (4, 'N4', 'Deleted shopping', 12, 4, 0, 0, \(raw(-9000)), \(raw(-60))),
              (5, 'N5', 'Marked shopping', 10, 5, 0, 1, \(raw(-9000)), \(raw(-70))),
              (6, 'N6', 'Long note', 11, 6, 0, 0, \(raw(-9000)), \(raw(-300)))
            """,
            "INSERT INTO ZICNOTEDATA VALUES (1, 1, \(blob("Shopping list\nbuy café beans and milk"))), (2, 2, \(blob("Project plan\nship the shopping feature in March"))), (3, 3, \(blob("Locked shopping\nsecret"))), (4, 4, \(blob("Deleted shopping\ngone"))), (5, 5, \(blob("Marked shopping\ngone"))), (6, 6, \(blob("Long note\n" + long)))",
        ])
    }
}
