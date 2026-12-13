cmake_minimum_required(VERSION 3.16)
project(xplayer_smb LANGUAGES CXX)

set(SMB2_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/smb2/build/install/ohos-arm64")
if(NOT EXISTS "${SMB2_ROOT}/lib/libsmb2.a" OR NOT EXISTS "${SMB2_ROOT}/include/smb2/libsmb2.h")
  message(FATAL_ERROR "Build the pinned libsmb2 first: powershell -File third_party/smb2/build-ohos-smb2.ps1")
endif()

add_library(xplayer_smb SHARED smb_readonly_napi.cpp)
target_compile_features(xplayer_smb PRIVATE cxx_std_17)
target_include_directories(xplayer_smb PRIVATE "${SMB2_ROOT}/include")
target_link_libraries(xplayer_smb PRIVATE "${SMB2_ROOT}/lib/libsmb2.a" libace_napi.z.so)
target_link_options(xplayer_smb PRIVATE "-Wl,--exclude-libs,ALL" "-Wl,--no-undefined")

set(TORRENT_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/libtorrent/build/install/ohos-arm64")
if(NOT EXISTS "${TORRENT_ROOT}/lib/libtorrent-rasterbar.a")
  message(FATAL_ERROR "Build the pinned libtorrent first: powershell -File third_party/libtorrent/build-ohos-libtorrent.ps1")
endif()
add_library(xplayer_torrent SHARED torrent_napi.cpp)
target_compile_features(xplayer_torrent PRIVATE cxx_std_17)
target_compile_options(xplayer_torrent PRIVATE -fexceptions)
target_compile_definitions(xplayer_torrent PRIVATE TORRENT_USE_OPENSSL TORRENT_USE_LIBCRYPTO TORRENT_SSL_PEERS OPENSSL_NO_SSL2 BOOST_ASIO_NO_DEPRECATED)
target_include_directories(xplayer_torrent SYSTEM PRIVATE "${TORRENT_ROOT}/include")
target_link_libraries(xplayer_torrent PRIVATE
  "${TORRENT_ROOT}/lib/libtorrent-rasterbar.a"
  "${TORRENT_ROOT}/lib/libssl.a"
  "${TORRENT_ROOT}/lib/libcrypto.a"
  libnet_connection.so libace_napi.z.so)
target_link_options(xplayer_torrent PRIVATE "-Wl,--wrap=socket" "-Wl,--exclude-libs,ALL" "-Wl,--no-undefined")
