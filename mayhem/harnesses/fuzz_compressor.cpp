// Fuzz FASTBuild's compressed-blob formats: Compressor (custom header + LZ4/Zstd), used for cache
// entries and network job payloads, and MultiBuffer (the multi-file job-result/cache container).
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/Helpers/Compressor.h"
#include "Tools/FBuild/FBuildCore/Helpers/MultiBuffer.h"
#include "Core/Strings/AString.h"
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern "C" int LLVMFuzzerTestOneInput( const uint8_t * data, size_t size )
{
    static FuzzEnvironment env;
    static AString outFile;
    if ( outFile.IsEmpty() )
    {
        const char * tmp = getenv( "TMPDIR" );
        char path[ 4096 ];
        snprintf( path, sizeof( path ), "%s/fastbuild_fuzz_XXXXXX", ( tmp && *tmp ) ? tmp : "/tmp" );
        int fd = mkstemp( path );
        if ( fd >= 0 )
        {
            close( fd );
        }
        outFile = path;
    }

    // Callers (Client/Server/Cache) always gate Decompress() on IsValidData() (Compressor.h contract).
    if ( Compressor::IsValidData( data, size ) )
    {
        Compressor c;
        (void)c.Decompress( data );
    }

    // MultiBuffer (kMaxFiles = 4): as the client does with a job result (decompress, then extract each file).
    MultiBuffer mb( data, size );
    if ( mb.Decompress() )
    {
        for ( size_t i = 0; i < 4; ++i )
        {
            if ( !mb.ExtractFile( i, outFile ) )
            {
                break;
            }
        }
    }
    return 0;
}
