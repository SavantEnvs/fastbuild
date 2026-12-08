// Fuzz CIncludeParser: dependency extraction from preprocessed source / compiler output.
// First byte selects the parser (GCC/Clang preprocessed, MSVC preprocessed, MSVC /showIncludes output).
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/Helpers/CIncludeParser.h"
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

extern "C" int LLVMFuzzerTestOneInput( const uint8_t * data, size_t size )
{
    static FuzzEnvironment env;
    if ( size < 1 )
    {
        return -1;
    }
    const uint8_t mode = data[ 0 ] % 3;
    ++data;
    --size;
    // The parsers expect a NUL-terminated buffer (compiler output is always terminated by the caller).
    char * buf = (char *)malloc( size + 1 );
    memcpy( buf, data, size );
    buf[ size ] = 0;
    CIncludeParser p;
    switch ( mode )
    {
        case 0: (void)p.ParseGCC_Preprocessed( buf, size ); break;
        case 1: (void)p.ParseMSCL_Preprocessed( buf, size ); break;
        default: (void)p.ParseMSCL_Output( buf, size ); break;
    }
    free( buf );
    return 0;
}
