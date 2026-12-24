# Built only when android/app/libs/discord_partner_sdk.aar is present
# (see enableDiscordSdk in android/app/build.gradle.kts).
cmake_minimum_required(VERSION 3.22.1)
project(kotone_discord_presence LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(discord_partner_sdk REQUIRED CONFIG)

add_library(kotone_discord_presence SHARED discord_presence_jni.cpp)
target_link_libraries(
  kotone_discord_presence
  PRIVATE discord_partner_sdk::discord_partner_sdk log)
# Devices with 16 KB memory pages.
target_link_options(kotone_discord_presence PRIVATE "-Wl,-z,max-page-size=16384")
