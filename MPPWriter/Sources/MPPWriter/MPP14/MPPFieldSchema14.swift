#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Self-describing MPP14 FieldMap14 protocol schema descriptors.
internal enum MPPFieldSchema14 {
    struct TableSchema: Sendable {
        let block0Count: Int
        let totalCount: Int
        let block0Data: Data
        let fullData: Data
    }

    struct PresenceMaps: Sendable {
        let s1: [UInt16: Int]
        let s2: [UInt16: Int]
    }

    private static let raw114: [Int: (block0: Int, total: Int, b64: String)] = [
        0x14: (307, 977, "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"),
        0x15: (225, 553, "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"),
        0x16: (9, 16, "XZBLDsIgEIa/UlpfISG6MD5qGlceg6XxHC48q0fxEhgepVNmBx8/M99Aqi2wwZkRaNFMpTPrceZRsXVmqyrXAN7DPp4Se6PKfxM7hj9tYqrK7ULOzjkia5SO75z5pv5qZkr1wAFnfnY5p/etSvM687IwsKzgcMn9nthybzO7ZgfJxsyGio3C4STcu7AJwe6C9WVOHf1uxe8jHLrodw5+Ytd/"),
        0x17: (205, 561, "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"),
        0x18: (8, 11, "bc/LCYAwEITh3xjxgYSgqFePlpGjhdh/C4pxhCjZQyB8OwMLz3TxDW4FSmz8FcB5wgj42zwcmI8NQKPca/dYdRqC25JO4v5jVcZ6WS0zSaeTdRnzsjbT+d436YY9bn9zs3KprbLlZxc="),
        0x19: (10, 18, "bc9NCsIwEAXg12lagj8QFCPiD116jC49iIfzLJ5JiM702YTQWXTRL2/yAkyzsu8YhwC0cPiPozVqyNYASAnYAxDmnpA5o7az89mkyrkqJ0WuwxjvNM34wvrCWvb07LmteupsaGvmhPfBdjbiLD/G97QnI3N77nwgzP8D7aQ7Kxtoh8X7RHoAx5+9gr7TF9Zal6hdAnAteqTkzM40j0/K1pldFq03u1Xv+wI="),
    ]

    private static let raw214: [Int: String] = [
        0x0: "7dAxCoNAEEDRnyUgaC6QKlfwCAGP4AVWu4VUOVG8mG2OELtNE8RGUJIixX9T/G4Y5kqgpKHjRqLnTgKGcc9A4PT1jl8IVH9xhyRJkiRJkiRJkrTNEajPByaeORfMjbSvZXl8Gi8+TZK04g0=",
        0x1: "rc49CoNAAAXhj7SeZWFZN/6Uy6r3MJ1glTbkMLlYziJ4A8E3zcA072Mxi0ZR1auCXjGflqWzB6PsKQmKSVQUg07WmiSDL3abl7cNv/8V3LKHRrVe+MEB",
        0x2: "Y2QAAA==",
        0x3: "Y2BgYAAA",
        0x4: "Y2BgYAAA",
        0x5: "W8fCwAAA",
        0x6: "S2ZlYAAA",
        0x7: "U2NwZ0hkyGMoYShhUGBwZshgSGQoYihhoD4AAA==",
        0x8: "C2HIZMhlSGVQY8hhyGTIY0hloBUAAA==",
        0x9: "Y2AAAA==",
        0xA: "Y2QAAA==",
        0xC: "Y2AAAA==",
        0xD: "Y2AAAA==",
        0xE: "Y2D4OgpGMGBgAAA=",
        0xF: "Y2D4OgpGMGBgAAA=",
        0x10: "42AAAA==",
        0x11: "Y2UAAA==",
        0x12: "Y2QAAA==",
        0x14: "Y2QAAA==",
        0x15: "Y2QAAA==",
        0x16: "Y2AAAA==",
        0x17: "+/8fAA==",
        0x18: "+/8fAA==",
        0x19: "Y2QAAA==",
        0x1A: "Y2QAAA==",
        0x1B: "+/oVAA==",
        0x1C: "Y2QAAA==",
        0x1D: "+////38A",
        0x1E: "+////38A",
        0x1F: "Y2AAAA==",
        0x20: "Y2QAAA==",
        0x21: "Y2AAAA==",
        0x22: "7cGxDYAgEADAmwh6t8GE4BdPLHR0e/Yw3A2nVzhUVWrCdGuGrrg8Et/2Syw=",
        0x23: "bdCxCsIwFEbh05sgpS5axUkhZBIcfIU7+igOIuLoy0dyey1B/YcO+XoIBKYN9tWUgEDks+gmaDoCPdfZbm7BTRA774BSYLR+sqVb3d27Ec1tV/dw2/yxp9vO7UA/Wymd/bhAk5jRmJit0fxrwWyL5uHLXn7fCc31XS6smi5ad0bzvune",
        0x24: "bc8xCoAwDIXh37aI1kWcFTJ6jIwexUE8rtdRjFFEzFCa91HSwFXZThUBIom7kltAZQQq5scWt+gWCJYXwL5DZ+8va9wwK6wpUTkvA7wsmFWo9B9bfV7985fNLfsOE63lBw==",
        0x25: "S2dIYihlyGSwYtBn0GdIh/L0GCoYchlyGBgYvo6CYQ0YGAA=",
        0x26: "bc8xCoAwDIXh37aI1kWcFTJ6jIwexUE8rtdRjFFEzFCa91HSwFXZThUBIom7kltAZQQq5scWt+gWCJYXwL5DZ+8va9wwK6wpUTkvA7wsmFWo9B9bfV7985fNLfsOE63lBw==",
        0x27: "+/p1FIyCr18ZGAA=",
        0x28: "Y2QAAA==",
        0x29: "Y2AAAA==",
        0x2A: "Xc8xCoAwDIXh3ygiKijuQqGLx8joURzE0etXGqOIb8iQLwkE7rRWNQSgpOJJ5SZoWICG7bXdrXQTxPoFkBJMtn9b55Zz+F6PxmwzzWspFTZYo0HM+JiYdWhsf3b6zQGN+YeV0foX",
        0x2B: "Y2AAAA==",
        0x2C: "Xc87CoAwEEXRmxj8NmKtkC4uY0qXYiHi/hsl4yjiK0IyhzcQuNPqKTECBYEnwcwjcQZq1tc2s8LM43XugPOEQfu3dWY5u/UqJH17aM/po0RivkzwMa/WIGn82WE7WyTlPyz0Or8A",
        0x2D: "Y2QAAA==",
        0x2E: "Y2QAAA==",
        0x31: "a2DgYAAA",
        0x32: "Y2D4zwAA",
        0x33: "k2JgYPj6lZGBkeHrVyYGBoYIJ88gHgYQAAA=",
        0x40: "bc+xCsIwFIXhv2nR2KqIu9Cp+AwKkkXwURzEQRwcHBwcHBx840jTYylyz5CE+3ESAl3KtIZ6DeQU/FLInMxz7O0ky2UOl+YZECMsU7+zStbmrN6Y0Py/d5F5mRv0rrKJ0bvJSsPussqwh2xq2FM2M+wlmxv2lm0NizFLHxoR6vawgoF1+4bQeGCP7+2jO3eEpgYOLNL8Cw==",
        0x4E: "Y2CAAC4w6aCpwMDAwMzAwgAD//9DaEYGB00OBgYGFwYOuBwLVJ8gVJ8HgwBYHAA=",
        0x6B: "Xc4xCoBQCIDhP98jopZoLrKtYzh2lIbo/luRWUQOon6Iwh21Z1MFEpkncphgOgMV62tbWAoTxOcFcBzQ+f5tTRhuhTclplcxwMfEbcSm/md73FNsuv5caH1+Ag==",
        0xA2: "Xc89CoAwDIbhtz+IP4s4K3R06R0yehQH8bheRzFGkWYIbR/6pYWnWu2SEhCIvBXNPJJmoGb9bDMLZh6v5w44Txj0/mOdGWpONxWS7sUEP/NqNZLHwnab1yC5fMth1iL5/sNC/8sMmtkVmRc=",
    ]

    private static let cache114: [Int: TableSchema] = {
        var out: [Int: TableSchema] = [:]
        for (k, v) in raw114 {
            let compressed = Data(base64Encoded: v.b64)!
            let full = RawInflate.decompress(compressed)
            let sub = Data(full.prefix(v.block0 * 28))
            out[k] = TableSchema(block0Count: v.block0, totalCount: v.total, block0Data: sub, fullData: full)
        }
        return out
    }()

    private static let cache214: [Int: Data] = {
        var out: [Int: Data] = [:]
        for (k, b64) in raw214 {
            out[k] = RawInflate.decompress(Data(base64Encoded: b64)!)
        }
        return out
    }()

    private static let presenceCache114: [Int: PresenceMaps] = {
        var out: [Int: PresenceMaps] = [:]
        for (id, sch) in cache114 {
            let r = BinaryReader(sch.fullData)
            var s1: [UInt16: Int] = [:]
            var s2: [UInt16: Int] = [:]
            for i in 0..<sch.block0Count {
                let off = i * 28
                guard off + 14 <= r.count else { break }
                if r.readUInt16LE(at: off + 4) == 0xFFFF {
                    let fid = r.readUInt16LE(at: off + 12)
                    if s1[fid] == nil { s1[fid] = i }
                }
            }
            for i in sch.block0Count..<sch.totalCount {
                let off = i * 28
                guard off + 14 <= r.count else { break }
                if r.readUInt16LE(at: off + 4) == 0xFFFF {
                    let fid = r.readUInt16LE(at: off + 12)
                    if s2[fid] == nil { s2[fid] = i - sch.block0Count }
                }
            }
            out[id] = PresenceMaps(s1: s1, s2: s2)
        }
        return out
    }()

    static func dataSchema(for id: Int) -> TableSchema {
        cache114[id]!
    }

    static func varPresenceMaps(for id: Int) -> PresenceMaps {
        presenceCache114[id]!
    }

    static func viewSchema(for id: Int) -> Data {
        cache214[id]!
    }
}
