// Fuzz the worker-side tool-manifest deserializer (Server::Process(MsgManifest) payload).
// Input = 8-byte toolId (from the MsgManifest header, also client-controlled) + manifest payload.
//
// Filesystem side effects: like a real worker, DeserializeFromRemote calls utimes() on and
// read-only opens each listed file under FBuild::GetTempDir()/_fbuild.tmp/worker/toolchain.<id>/.
// The harness points FASTBUILD_TEMP_PATH (upstream's override) at a fresh mkdtemp() dir that
// nothing ever writes to, so those lookups miss and no input can depend on an earlier one.
// A file name containing "../" can still escape that dir (an upstream path-traversal issue);
// the effects are then limited to touching the mtime of an existing file and opening it
// read-only. Nothing is created, written or deleted.
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/Helpers/ToolManifest.h"
#include "Core/FileIO/ConstMemoryStream.h"
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdlib.h>

static bool SetScratchTempDir()
{
    char dir[] = "/tmp/fuzz_tool_manifest.XXXXXX";
    if ( mkdtemp( dir ) == nullptr )
    {
        abort();
    }
    return setenv( "FASTBUILD_TEMP_PATH", dir, 1 ) == 0;
}

extern "C" int LLVMFuzzerTestOneInput( const uint8_t * data, size_t size )
{
    static const bool scratch = SetScratchTempDir();
    (void)scratch;
    static FuzzEnvironment env;
    if ( size < sizeof( uint64_t ) )
    {
        return -1;
    }
    uint64_t toolId;
    memcpy( &toolId, data, sizeof( toolId ) );
    ConstMemoryStream ms( data + sizeof( toolId ), size - sizeof( toolId ) );
    ToolManifest m( toolId );
    (void)m.DeserializeFromRemote( ms );
    return 0;
}
