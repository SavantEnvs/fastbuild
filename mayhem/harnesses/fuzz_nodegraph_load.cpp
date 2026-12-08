// Fuzz the FASTBuild dependency database (.fdb) loader: NodeGraph::Load, as run by fbuild on startup.
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/Graph/NodeGraph.h"
#include "Core/FileIO/ConstMemoryStream.h"
#include "Core/Math/xxHash.h"
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <stdlib.h>

// The .fdb records the absolute path it was saved to and Load() refuses a "moved" DB
// (NodeGraph::ReadHeaderAndUsedFiles -> ArePathsEqual). The seeds (mayhem/harnesses/gen_seeds.cpp)
// were saved as /mayhem/Code/fuzz.fdb, so the same absolute path is passed here: it is only compared
// as a string (nothing is read from or written to it) and does not depend on the process cwd.
static const char * const kFdbPath = "/mayhem/Code/fuzz.fdb";

extern "C" int LLVMFuzzerTestOneInput( const uint8_t * data, size_t size )
{
    static FuzzEnvironment env;
    // The 16-byte NodeGraphHeader carries an xxHash3 of the rest of the file (m_ContentHash at
    // offset 8). It is a non-cryptographic integrity checksum that any writer of an .fdb computes
    // (NodeGraph::Save), not input validation; it is recomputed here, as fbuild's own Save does, so
    // mutated bodies reach the node loaders instead of all failing the checksum. All other bytes,
    // including the magic and version, are passed through as fuzzed.
    uint8_t * buf = static_cast<uint8_t *>( malloc( size ? size : 1 ) );
    if ( size ) { memcpy( buf, data, size ); }
    const size_t kHeaderSize = 16;
    static_assert( sizeof( NodeGraphHeader ) == kHeaderSize, "NodeGraphHeader layout" );
    if ( size >= kHeaderSize )
    {
        const uint64_t hash = xxHash3::Calc64Big( buf + kHeaderSize, size - kHeaderSize );
        memcpy( buf + 8, &hash, sizeof( hash ) );
    }
    {
        ConstMemoryStream ms( buf, size );
        NodeGraph ng( 8 );
        (void)ng.Load( ms, kFdbPath );
    }
    free( buf );
    return 0;
}
