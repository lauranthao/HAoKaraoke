import CommonCrypto
import CryptoKit
import Foundation

/// 网易 EAPI 加密通道（Phase 1 实测验证过的方案，自己写的实现）。
/// 请求：params = AES-128-ECB(PKCS7) 加密后的 hex（大写），key 是公开的 EAPI key。
/// 响应：直接是 JSON；解析失败时再按同样方式 AES 解密一次。
enum EAPICrypto {
    static let key = "e82ckenh8dichen8"

    /// 拼出 eapi 请求的 params 参数。
    static func params(apiPath: String, payload: [String: Any]) -> String? {
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let json = String(data: jsonData, encoding: .utf8) else { return nil }
        let digest = md5Hex("nobody\(apiPath)use\(json)md5forencrypt")
        let message = "\(apiPath)-36cd479b6b5-\(json)-36cd479b6b5-\(digest)"
        guard let encrypted = aesECBEncrypt(Data(message.utf8)) else { return nil }
        return encrypted.map { String(format: "%02X", $0) }.joined()
    }

    /// 响应体先当 JSON 解析，失败再 AES 解密后解析。
    static func decodeResponse(_ data: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: data, options: []),
           let dict = json as? [String: Any] {
            return dict
        }
        guard let decrypted = aesECBDecrypt(data),
              let json = try? JSONSerialization.jsonObject(with: decrypted, options: []),
              let dict = json as? [String: Any] else { return nil }
        return dict
    }

    static func md5Hex(_ string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func aesECBEncrypt(_ data: Data) -> Data? {
        crypt(data, operation: CCOperation(kCCEncrypt))
    }

    static func aesECBDecrypt(_ data: Data) -> Data? {
        crypt(data, operation: CCOperation(kCCDecrypt))
    }

    private static func crypt(_ data: Data, operation: CCOperation) -> Data? {
        guard let keyData = key.data(using: .utf8), keyData.count == kCCKeySizeAES128 else { return nil }
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        // 长度先取到局部变量：withUnsafeBytes 闭包里再读原 Data 的 count
        // 会和独占访问冲突（构建 #3 的错）。
        let dataLength = data.count
        let keyLength = keyData.count
        let outputLength = output.count
        let status = output.withUnsafeMutableBytes { outputPtr in
            data.withUnsafeBytes { dataPtr in
                keyData.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                        keyPtr.baseAddress, keyLength,
                        nil,
                        dataPtr.baseAddress, dataLength,
                        outputPtr.baseAddress, outputLength,
                        &moved
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        output.count = moved
        return output
    }
}
