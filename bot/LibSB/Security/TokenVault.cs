using System.Security.Cryptography;
using System.Text;

namespace LibSwitchboard.Security;

/// <summary>
/// Encrypts what is kept on disk with AES-GCM. The key comes from a secret that isn't stored next to the data.
/// </summary>
public class TokenVault
{
    private const byte Version = 1;
    private const int NonceSize = 12;
    private const int TagSize = 16;

    private readonly byte[] _key;

    public TokenVault(string secret)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(secret);
        _key = HKDF.DeriveKey(HashAlgorithmName.SHA256, Encoding.UTF8.GetBytes(secret), 32,
            info: Encoding.UTF8.GetBytes("switchboard-bot/role-connections/v1"));
    }

    /// <param name="text">What to encrypt.</param>
    /// <param name="owner">Who it belongs to. The same one is needed to decrypt it.</param>
    public string Encrypt(string text, string owner)
    {
        byte[] plain = Encoding.UTF8.GetBytes(text);
        byte[] result = new byte[1 + NonceSize + TagSize + plain.Length];
        result[0] = Version;
        var nonce = result.AsSpan(1, NonceSize);
        RandomNumberGenerator.Fill(nonce);
        using var aes = new AesGcm(_key, TagSize);
        aes.Encrypt(nonce, plain, result.AsSpan(1 + NonceSize + TagSize), result.AsSpan(1 + NonceSize, TagSize), Encoding.UTF8.GetBytes(owner));
        return Convert.ToBase64String(result);
    }

    /// <summary>
    /// The text, or null if it was changed, belongs to someone else, or was encrypted with another secret.
    /// </summary>
    public string? Decrypt(string encrypted, string owner)
    {
        try
        {
            byte[] data = Convert.FromBase64String(encrypted);
            if (data.Length < 1 + NonceSize + TagSize || data[0] != Version) return null;
            byte[] plain = new byte[data.Length - 1 - NonceSize - TagSize];
            using var aes = new AesGcm(_key, TagSize);
            aes.Decrypt(data.AsSpan(1, NonceSize), data.AsSpan(1 + NonceSize + TagSize), data.AsSpan(1 + NonceSize, TagSize), plain, Encoding.UTF8.GetBytes(owner));
            return Encoding.UTF8.GetString(plain);
        }
        catch (Exception e) when (e is CryptographicException or FormatException)
        {
            return null;
        }
    }
}
