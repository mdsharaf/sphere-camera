cmake_minimum_required(VERSION 3.18)
project(sphere_stitcher LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(sphere_stitcher SHARED
    stitcher.cpp
)

target_include_directories(sphere_stitcher PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}
)

# Optional: Point OpenCV_DIR to the prebuilt OpenCV Android SDK / iOS framework
# (e.g. -DOpenCV_DIR=/path/to/OpenCV-android-sdk/sdk/native/jni)
find_package(OpenCV QUIET COMPONENTS core imgproc imgcodecs stitching)
if(OpenCV_FOUND)
    message(STATUS "OpenCV found: ${OpenCV_VERSION} — enabling full spherical stitching")
    target_compile_definitions(sphere_stitcher PRIVATE HAVE_OPENCV=1)
    target_include_directories(sphere_stitcher PRIVATE ${OpenCV_INCLUDE_DIRS})
    target_link_libraries(sphere_stitcher PRIVATE ${OpenCV_LIBS})
else()
    message(WARNING "OpenCV not found. Building stub library (set OpenCV_DIR to enable stitching).")
endif()
