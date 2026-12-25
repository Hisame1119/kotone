// JNI layer over the Discord Social SDK for Android direct Rich Presence.
//
// Every function runs on the Android main thread (see DiscordPresenceBridge.kt),
// so no locking is needed. Track data must never be logged here.
#include <android/log.h>
#include <jni.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#define DISCORDPP_IMPLEMENTATION
#include <discordpp.h>

namespace {

constexpr const char* kTag = "KotoneDiscord";

std::unique_ptr<discordpp::Client> g_client;
uint64_t g_application_id = 0;
// Set from an SDK callback; the client is dropped later, outside the callback.
bool g_failed = false;

// Kotlin passes UTF-8 bytes because JNI's own string encoding breaks emoji.
std::optional<std::string> ToString(JNIEnv* env, jbyteArray bytes) {
  if (bytes == nullptr) return std::nullopt;
  const jsize length = env->GetArrayLength(bytes);
  if (length <= 0) return std::nullopt;
  std::string out(static_cast<size_t>(length), '\0');
  env->GetByteArrayRegion(bytes, 0, length,
                          reinterpret_cast<jbyte*>(out.data()));
  return out;
}

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_io_github_hisame1119_ytm_1lyrics_DiscordPresenceBridge_nativeUpdate(
    JNIEnv* env, jobject, jlong application_id, jbyteArray name,
    jbyteArray details, jbyteArray state, jbyteArray large_text,
    jbyteArray large_image, jlong start_ms, jlong end_ms,
    jint status_display_type) {
  const auto id = static_cast<uint64_t>(application_id);
  if (id == 0) return JNI_FALSE;
  if (!g_client || g_application_id != id) {
    g_client = std::make_unique<discordpp::Client>();
    g_client->SetApplicationId(id);
    g_application_id = id;
  }
  g_failed = false;

  discordpp::Activity activity;
  activity.SetType(discordpp::ActivityTypes::Listening);
  if (auto value = ToString(env, name)) activity.SetName(*value);
  activity.SetDetails(ToString(env, details));
  activity.SetState(ToString(env, state));
  activity.SetStatusDisplayType(
      static_cast<discordpp::StatusDisplayTypes>(status_display_type));

  if (auto image = ToString(env, large_image)) {
    discordpp::ActivityAssets assets;
    assets.SetLargeImage(image);
    assets.SetLargeText(ToString(env, large_text));
    activity.SetAssets(assets);
  }

  // Both values are milliseconds since the Unix epoch.
  if (start_ms > 0) {
    discordpp::ActivityTimestamps timestamps;
    timestamps.SetStart(static_cast<uint64_t>(start_ms));
    if (end_ms > start_ms) timestamps.SetEnd(static_cast<uint64_t>(end_ms));
    activity.SetTimestamps(timestamps);
  }

  g_client->UpdateRichPresence(
      std::move(activity), [](const discordpp::ClientResult& result) {
        if (result.Successful()) {
          __android_log_print(ANDROID_LOG_DEBUG, kTag, "update ok");
          return;
        }
        g_failed = true;
        __android_log_print(ANDROID_LOG_WARN, kTag, "update failed type=%d",
                            static_cast<int>(result.Type()));
      });
  return JNI_TRUE;
}

// Runs pending SDK callbacks. Returns false once the last update has failed.
extern "C" JNIEXPORT jboolean JNICALL
Java_io_github_hisame1119_ytm_1lyrics_DiscordPresenceBridge_nativePump(
    JNIEnv*, jobject) {
  if (!g_client) return JNI_FALSE;
  discordpp::RunCallbacks();
  return g_failed ? JNI_FALSE : JNI_TRUE;
}

extern "C" JNIEXPORT void JNICALL
Java_io_github_hisame1119_ytm_1lyrics_DiscordPresenceBridge_nativeClear(
    JNIEnv*, jobject) {
  if (g_client) g_client->ClearRichPresence();
}

// Drops the client, which also releases the connection to the Discord app.
extern "C" JNIEXPORT void JNICALL
Java_io_github_hisame1119_ytm_1lyrics_DiscordPresenceBridge_nativeRelease(
    JNIEnv*, jobject) {
  g_client.reset();
  g_application_id = 0;
  g_failed = false;
}
