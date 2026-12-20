#include "browser_logins.h"

#include <gcrypt.h>
#include <libsecret/secret.h>
#include <libsoup/soup.h>
#include <webkit2/webkit2.h>

#include <cstring>
#include <string>
#include <vector>

struct _BrowserLogins {
  FlMethodChannel* channel;
};

void browser_logins_keep_cookies(const gchar* data_dir) {
  WebKitWebContext* context = webkit_web_context_get_default();
  WebKitCookieManager* manager =
      webkit_web_context_get_cookie_manager(context);
  g_mkdir_with_parents(data_dir, 0700);
  g_autofree gchar* path = g_build_filename(data_dir, "cookies.sqlite", NULL);
  webkit_cookie_manager_set_persistent_storage(
      manager, path, WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
}

// Chrome on Linux keeps the password of its cookie key in the keyring
// ("Chrome Safe Storage"), under this schema; without a keyring it uses
// "peanuts" and writes v10 values.
static gchar* lookup_password(const gchar* application) {
  static const SecretSchema v2 = {
      "chrome_libsecret_os_crypt_password_v2",
      SECRET_SCHEMA_DONT_MATCH_NAME,
      {{"application", SECRET_SCHEMA_ATTRIBUTE_STRING},
       {"NULL", SECRET_SCHEMA_ATTRIBUTE_STRING}}};
  static const SecretSchema v1 = {
      "chrome_libsecret_os_crypt_password_v1",
      SECRET_SCHEMA_DONT_MATCH_NAME,
      {{"application", SECRET_SCHEMA_ATTRIBUTE_STRING},
       {"NULL", SECRET_SCHEMA_ATTRIBUTE_STRING}}};
  gchar* found = secret_password_lookup_sync(&v2, nullptr, nullptr,
                                             "application", application,
                                             nullptr);
  if (found == nullptr) {
    found = secret_password_lookup_sync(&v1, nullptr, nullptr, "application",
                                        application, nullptr);
  }
  return found;
}

// PBKDF2-HMAC-SHA1, salt "saltysalt", one iteration, 16 bytes: Chrome's
// cookie key on Linux.
static bool derive_key(const gchar* password, guint8 key[16]) {
  static const char salt[] = "saltysalt";
  return gcry_kdf_derive(password, strlen(password), GCRY_KDF_PBKDF2,
                         GCRY_MD_SHA1, salt, sizeof(salt) - 1, 1, 16,
                         key) == 0;
}

// AES-128-CBC with an IV of sixteen spaces and PKCS#7 padding. False for
// anything that does not decrypt to a whole padded block.
static bool decrypt_value(const guint8 key[16], const guint8* data,
                          size_t length, std::string* out) {
  if (length == 0 || length % 16 != 0) return false;
  gcry_cipher_hd_t cipher;
  if (gcry_cipher_open(&cipher, GCRY_CIPHER_AES128, GCRY_CIPHER_MODE_CBC,
                       0) != 0) {
    return false;
  }
  guint8 iv[16];
  memset(iv, ' ', sizeof(iv));
  std::vector<guint8> plain(length);
  const bool ok = gcry_cipher_setkey(cipher, key, 16) == 0 &&
                  gcry_cipher_setiv(cipher, iv, 16) == 0 &&
                  gcry_cipher_decrypt(cipher, plain.data(), length, data,
                                      length) == 0;
  gcry_cipher_close(cipher);
  if (!ok) return false;
  const guint8 pad = plain[length - 1];
  if (pad == 0 || pad > 16) return false;
  for (size_t i = length - pad; i < length; i++) {
    if (plain[i] != pad) return false;
  }
  out->assign(reinterpret_cast<const char*>(plain.data()), length - pad);
  return true;
}

static const gchar* string_of(FlValue* map, const gchar* key) {
  FlValue* v = fl_value_lookup_string(map, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(v)
             : nullptr;
}

static gint64 int_of(FlValue* map, const gchar* key, gint64 fallback) {
  FlValue* v = fl_value_lookup_string(map, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_INT
             ? fl_value_get_int(v)
             : fallback;
}

static bool bool_of(FlValue* map, const gchar* key) {
  FlValue* v = fl_value_lookup_string(map, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(v);
}

// The cookie's value: Chrome's plain `value` when it has one, else its
// `encrypted_value` decrypted. From database version 24 the plaintext
// starts with the SHA-256 of the host (32 bytes), which is not the value.
static bool value_of(FlValue* cookie, const guint8 key_v10[16],
                     const guint8* key_v11, gint64 meta_version,
                     std::string* out) {
  const gchar* plain = string_of(cookie, "value");
  if (plain != nullptr && plain[0] != '\0') {
    out->assign(plain);
    return true;
  }
  FlValue* enc = fl_value_lookup_string(cookie, "encrypted");
  if (enc == nullptr || fl_value_get_type(enc) != FL_VALUE_TYPE_UINT8_LIST) {
    return false;
  }
  const guint8* data = fl_value_get_uint8_list(enc);
  const size_t length = fl_value_get_length(enc);
  if (length < 3) return false;
  const guint8* key = nullptr;
  if (memcmp(data, "v10", 3) == 0) {
    key = key_v10;
  } else if (memcmp(data, "v11", 3) == 0) {
    key = key_v11;
  }
  if (key == nullptr) return false;
  if (!decrypt_value(key, data + 3, length - 3, out)) return false;
  if (meta_version >= 24) {
    if (out->size() < 32) return false;
    out->erase(0, 32);
  }
  return true;
}

typedef struct {
  FlMethodCall* call;
  gint pending;
  gint added;
  gint failed;
} ImportJob;

static void import_finish(ImportJob* job) {
  g_autoptr(FlValue) result = fl_value_new_map();
  fl_value_set_string_take(result, "imported", fl_value_new_int(job->added));
  fl_value_set_string_take(result, "failed", fl_value_new_int(job->failed));
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  fl_method_call_respond(job->call, response, nullptr);
  g_object_unref(job->call);
  g_free(job);
}

static void cookie_added_cb(GObject* source, GAsyncResult* result,
                            gpointer user_data) {
  ImportJob* job = static_cast<ImportJob*>(user_data);
  if (webkit_cookie_manager_add_cookie_finish(WEBKIT_COOKIE_MANAGER(source),
                                              result, nullptr)) {
    job->added++;
  } else {
    job->failed++;
  }
  if (--job->pending == 0) import_finish(job);
}

// Chrome counts microseconds from 1601-01-01; 0 is a session cookie.
static constexpr gint64 kChromeToUnixSeconds = 11644473600LL;

static SoupSameSitePolicy same_site_of(gint64 chrome_value) {
  switch (chrome_value) {
    case 0:
      return SOUP_SAME_SITE_POLICY_NONE;
    case 2:
      return SOUP_SAME_SITE_POLICY_STRICT;
    default:
      return SOUP_SAME_SITE_POLICY_LAX;
  }
}

static FlMethodResponse* import_cookies(FlMethodCall* method_call) {
  FlValue* args = fl_method_call_get_args(method_call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return FL_METHOD_RESPONSE(
        fl_method_error_response_new("bad_args", "No arguments", nullptr));
  }
  FlValue* cookies = fl_value_lookup_string(args, "cookies");
  const gchar* application = string_of(args, "application");
  if (cookies == nullptr || fl_value_get_type(cookies) != FL_VALUE_TYPE_LIST ||
      application == nullptr ||
      (g_strcmp0(application, "chrome") != 0 &&
       g_strcmp0(application, "chromium") != 0)) {
    return FL_METHOD_RESPONSE(
        fl_method_error_response_new("bad_args", "No cookies", nullptr));
  }
  const gint64 meta_version = int_of(args, "metaVersion", 0);

  guint8 key_v10[16];
  guint8 key_v11[16];
  bool have_v11 = false;
  if (!derive_key("peanuts", key_v10)) {
    return FL_METHOD_RESPONSE(
        fl_method_error_response_new("crypto", "No AES", nullptr));
  }
  gchar* password = lookup_password(application);
  if (password != nullptr) {
    have_v11 = derive_key(password, key_v11);
    secret_password_free(password);
  }

  WebKitCookieManager* manager =
      webkit_web_context_get_cookie_manager(webkit_web_context_get_default());
  ImportJob* job = g_new0(ImportJob, 1);
  job->call = FL_METHOD_CALL(g_object_ref(method_call));
  job->pending = 1;  // Held until every cookie has gone out.
  const size_t count = fl_value_get_length(cookies);
  for (size_t i = 0; i < count; i++) {
    FlValue* c = fl_value_get_list_value(cookies, i);
    if (fl_value_get_type(c) != FL_VALUE_TYPE_MAP) continue;
    const gchar* name = string_of(c, "name");
    const gchar* host = string_of(c, "host");
    const gchar* path = string_of(c, "path");
    std::string value;
    if (name == nullptr || host == nullptr || host[0] == '\0' ||
        !value_of(c, key_v10, have_v11 ? key_v11 : nullptr, meta_version,
                  &value)) {
      job->failed++;
      continue;
    }
    SoupCookie* cookie = soup_cookie_new(
        name, value.c_str(), host, path != nullptr ? path : "/", -1);
    const gint64 expires = int_of(c, "expires", 0);
    if (expires > 0) {
      GDateTime* when = g_date_time_new_from_unix_utc(
          expires / 1000000 - kChromeToUnixSeconds);
      if (when != nullptr) {
        soup_cookie_set_expires(cookie, when);
        g_date_time_unref(when);
      }
    }
    soup_cookie_set_secure(cookie, bool_of(c, "secure"));
    soup_cookie_set_http_only(cookie, bool_of(c, "httpOnly"));
    soup_cookie_set_same_site_policy(cookie,
                                     same_site_of(int_of(c, "sameSite", 1)));
    job->pending++;
    webkit_cookie_manager_add_cookie(manager, cookie, nullptr,
                                     cookie_added_cb, job);
    soup_cookie_free(cookie);
    value.assign(value.size(), '\0');
  }
  memset(key_v11, 0, sizeof(key_v11));
  if (--job->pending == 0) import_finish(job);
  return nullptr;  // Answered by import_finish.
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "import") == 0) {
    response = import_cookies(method_call);
    if (response == nullptr) return;
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

BrowserLogins* browser_logins_new(FlBinaryMessenger* messenger) {
  if (!gcry_check_version(GCRYPT_VERSION)) return nullptr;
  gcry_control(GCRYCTL_INITIALIZATION_FINISHED, 0);
  BrowserLogins* self = g_new0(BrowserLogins, 1);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "brainiac/browser_logins",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  return self;
}

void browser_logins_free(BrowserLogins* self) {
  if (self == nullptr) return;
  g_clear_object(&self->channel);
  g_free(self);
}
