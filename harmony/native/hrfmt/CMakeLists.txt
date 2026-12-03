cmake_minimum_required(VERSION 3.5.0)
project(hrfmt C)

# HarmonyOS format converters: libmobi (AZW/AZW3 -> EPUB, AZW4 -> PDF),
# antiword (DOC -> HTML), libarchive+miniz (CBR -> CBZ, archive browsing,
# image folder -> CBZ).
# Built as its own .so (libhrfmt.so.1) so the 56MB MuPDF engine never needs a
# rebuild when a converter changes; entry/src/main/cpp links against it.

set(CMAKE_C_STANDARD 99)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

get_filename_component(REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
set(MOBI_ROOT "${REPO_ROOT}/Builder/jni/libmobi-0.12")
set(ANTIWORD_ROOT "${REPO_ROOT}/Builder/jni/libantiword-1.3.1")

if(NOT EXISTS "${MOBI_ROOT}/src/mobi.h")
    message(FATAL_ERROR "libmobi sources not found at ${MOBI_ROOT}")
endif()
if(NOT EXISTS "${ANTIWORD_ROOT}/antiword.h")
    message(FATAL_ERROR "antiword sources not found at ${ANTIWORD_ROOT}")
endif()

# libmobi core sources (Android.mk list, tools/ excluded: mobitool.c is a
# JNI/CLI entry with main()).
set(MOBI_SRC
    ${MOBI_ROOT}/src/buffer.c
    ${MOBI_ROOT}/src/compression.c
    ${MOBI_ROOT}/src/debug.c
    ${MOBI_ROOT}/src/encryption.c
    ${MOBI_ROOT}/src/index.c
    ${MOBI_ROOT}/src/memory.c
    ${MOBI_ROOT}/src/meta.c
    ${MOBI_ROOT}/src/opf.c
    ${MOBI_ROOT}/src/parse_rawml.c
    ${MOBI_ROOT}/src/read.c
    ${MOBI_ROOT}/src/sha1.c
    ${MOBI_ROOT}/src/structure.c
    ${MOBI_ROOT}/src/util.c
    ${MOBI_ROOT}/src/write.c
    ${MOBI_ROOT}/src/xmlwriter.c
    ${MOBI_ROOT}/src/randombytes.c
)

# antiword sources (Android.mk list minus main_u.c/main_ros.c, the JNI and
# RISC OS entry points).
set(ANTIWORD_SRC
    ${ANTIWORD_ROOT}/asc85enc.c
    ${ANTIWORD_ROOT}/blocklist.c
    ${ANTIWORD_ROOT}/chartrans.c
    ${ANTIWORD_ROOT}/datalist.c
    ${ANTIWORD_ROOT}/depot.c
    ${ANTIWORD_ROOT}/dib2eps.c
    ${ANTIWORD_ROOT}/doclist.c
    ${ANTIWORD_ROOT}/fail.c
    ${ANTIWORD_ROOT}/finddata.c
    ${ANTIWORD_ROOT}/findtext.c
    ${ANTIWORD_ROOT}/fmt_text.c
    ${ANTIWORD_ROOT}/fontlist.c
    ${ANTIWORD_ROOT}/fonts.c
    ${ANTIWORD_ROOT}/fonts_u.c
    ${ANTIWORD_ROOT}/hdrftrlist.c
    ${ANTIWORD_ROOT}/imgexam.c
    ${ANTIWORD_ROOT}/imgtrans.c
    ${ANTIWORD_ROOT}/jpeg2eps.c
    ${ANTIWORD_ROOT}/listlist.c
    ${ANTIWORD_ROOT}/misc.c
    ${ANTIWORD_ROOT}/notes.c
    ${ANTIWORD_ROOT}/options.c
    ${ANTIWORD_ROOT}/out2window.c
    ${ANTIWORD_ROOT}/output.c
    ${ANTIWORD_ROOT}/pdf.c
    ${ANTIWORD_ROOT}/pictlist.c
    ${ANTIWORD_ROOT}/png2eps.c
    ${ANTIWORD_ROOT}/postscript.c
    ${ANTIWORD_ROOT}/prop0.c
    ${ANTIWORD_ROOT}/prop2.c
    ${ANTIWORD_ROOT}/prop6.c
    ${ANTIWORD_ROOT}/prop8.c
    ${ANTIWORD_ROOT}/properties.c
    ${ANTIWORD_ROOT}/propmod.c
    ${ANTIWORD_ROOT}/rowlist.c
    ${ANTIWORD_ROOT}/sectlist.c
    ${ANTIWORD_ROOT}/stylelist.c
    ${ANTIWORD_ROOT}/stylesheet.c
    ${ANTIWORD_ROOT}/summary.c
    ${ANTIWORD_ROOT}/tabstop.c
    ${ANTIWORD_ROOT}/text.c
    ${ANTIWORD_ROOT}/unix.c
    ${ANTIWORD_ROOT}/utf8.c
    ${ANTIWORD_ROOT}/word2text.c
    ${ANTIWORD_ROOT}/worddos.c
    ${ANTIWORD_ROOT}/wordlib.c
    ${ANTIWORD_ROOT}/wordmac.c
    ${ANTIWORD_ROOT}/wordole.c
    ${ANTIWORD_ROOT}/wordwin.c
    ${ANTIWORD_ROOT}/xmalloc.c
    ${ANTIWORD_ROOT}/xml.c
)

add_library(hrfmt SHARED
    hr_format.c
    hr_miniz.c
    hr_mobi_convert.c
    hr_doc_convert.c
    hr_cbr_convert.c
    hr_folder_convert.c
    hr_archive.c
    ${MOBI_SRC}
    ${ANTIWORD_SRC}
)

target_include_directories(hrfmt PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${MOBI_ROOT}/src
    ${ANTIWORD_ROOT}
    ${LIBARCHIVE_INCLUDE_DIR}
)

target_compile_definitions(hrfmt PRIVATE USE_XMLWRITER)

# antiword: HR_ANTIWORD enables the output-stream/longjmp hooks (inert
# everywhere else, Android included); NDEBUG makes fail() a no-op.
set_source_files_properties(${ANTIWORD_SRC} PROPERTIES
    COMPILE_DEFINITIONS "HR_ANTIWORD;NDEBUG"
    COMPILE_OPTIONS "-w")

if(NOT LIBARCHIVE_STATIC)
    message(FATAL_ERROR "LIBARCHIVE_STATIC (path to libarchive.a) is required")
endif()
if(NOT EXISTS "${LIBARCHIVE_STATIC}")
    message(FATAL_ERROR "libarchive static library not found: ${LIBARCHIVE_STATIC}")
endif()

target_link_libraries(hrfmt PRIVATE ${LIBARCHIVE_STATIC} z)

# Output the SONAME the HAP stages: libhrfmt.so.1
set_target_properties(hrfmt PROPERTIES
    PREFIX "lib"
    OUTPUT_NAME "hrfmt"
    SUFFIX ".so.1")
