#include "security.h"
#include "secrets.h"

#include <esp_random.h>
#include <mbedtls/md.h>

namespace {

const char *kHexDigits = "0123456789abcdef";

String bytesToLowerHex(const uint8_t *bytes, size_t length) {
  String result;
  result.reserve(length * 2);
  for (size_t i = 0; i < length; ++i) {
    result += kHexDigits[(bytes[i] >> 4) & 0x0F];
    result += kHexDigits[bytes[i] & 0x0F];
  }
  return result;
}

}  // namespace

String hmacSha256Hex(const String &message) {
  const mbedtls_md_info_t *mdInfo =
      mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  if (mdInfo == NULL) {
    return String();
  }

  mbedtls_md_context_t ctx;
  mbedtls_md_init(&ctx);

  const uint8_t *key =
      reinterpret_cast<const uint8_t *>(DEVICE_SECRET);
  const uint8_t *data =
      reinterpret_cast<const uint8_t *>(message.c_str());

  int ret = mbedtls_md_setup(&ctx, mdInfo, 1);
  if (ret == 0) {
    ret = mbedtls_md_hmac_starts(&ctx, key, strlen(DEVICE_SECRET));
  }
  if (ret == 0) {
    ret = mbedtls_md_hmac_update(&ctx, data, message.length());
  }

  uint8_t out[32];
  if (ret == 0) {
    ret = mbedtls_md_hmac_finish(&ctx, out);
  }
  mbedtls_md_free(&ctx);

  if (ret != 0) {
    return String();
  }
  return bytesToLowerHex(out, sizeof(out));
}

String generateNonce() {
  uint8_t bytes[16];
  for (size_t i = 0; i < sizeof(bytes); i += 4) {
    const uint32_t value = esp_random();
    bytes[i] = static_cast<uint8_t>(value & 0xFFU);
    bytes[i + 1] = static_cast<uint8_t>((value >> 8) & 0xFFU);
    bytes[i + 2] = static_cast<uint8_t>((value >> 16) & 0xFFU);
    bytes[i + 3] = static_cast<uint8_t>((value >> 24) & 0xFFU);
  }
  return bytesToLowerHex(bytes, sizeof(bytes));
}

bool constantTimeEquals(const String &a, const String &b) {
  const size_t aLen = a.length();
  const size_t bLen = b.length();
  uint32_t diff = static_cast<uint32_t>(aLen ^ bLen);
  const size_t len = aLen > bLen ? aLen : bLen;
  for (size_t i = 0; i < len; ++i) {
    const uint8_t ca =
        i < aLen ? static_cast<uint8_t>(a[i]) : static_cast<uint8_t>(0);
    const uint8_t cb =
        i < bLen ? static_cast<uint8_t>(b[i]) : static_cast<uint8_t>(0);
    diff |= static_cast<uint32_t>(ca ^ cb);
  }
  return diff == 0;
}
