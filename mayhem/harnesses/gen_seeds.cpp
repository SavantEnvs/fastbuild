// One-off seed generator (not built by build.sh): writes the committed starter seeds for
// fuzz_nodegraph_load (real .fdb images from NodeGraph::Save) and fuzz_compressor (real
// Compressor/MultiBuffer blobs). Usage: gen_seeds <outdir-nodegraph> <outdir-compressor>
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/BFF/BFFParser.h"
#include "Tools/FBuild/FBuildCore/Graph/NodeGraph.h"
#include "Tools/FBuild/FBuildCore/Helpers/Compressor.h"
#include "Tools/FBuild/FBuildCore/Helpers/MultiBuffer.h"
#include "Core/FileIO/ChainedMemoryStream.h"
#include "Core/Containers/Array.h"
#include "Core/Strings/AString.h"
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static void WriteFile( const char * dir, const char * name, const void * d, size_t n )
{
    char p[ 4096 ];
    snprintf( p, sizeof( p ), "%s/%s", dir, name );
    FILE * f = fopen( p, "wb" );
    fwrite( d, 1, n, f );
    fclose( f );
}

static void SaveGraph( const char * dir, const char * name, const char * bff )
{
    // One process per graph: a Settings block may be declared only once per FBuild instance.
    const pid_t pid = fork();
    if ( pid != 0 ) { int st = 0; waitpid( pid, &st, 0 ); return; }
    NodeGraph ng( 8 );
    BFFParser p( ng );
    if ( !p.ParseFromString( "fuzz.bff", bff ) ) { fprintf( stderr, "parse failed: %s\n", name ); }
    ChainedMemoryStream cms( 4096 );
    ng.Save( cms, "/mayhem/Code/fuzz.fdb" ); // must match kFdbPath in fuzz_nodegraph_load.cpp
    AString all;
    for ( uint32_t i = 0; i < cms.GetNumPages(); ++i )
    {
        uint32_t sz;
        const char * pg = cms.GetPage( i, sz );
        AString chunk; chunk.Assign( pg, pg + sz ); all += chunk;
    }
    WriteFile( dir, name, all.Get(), all.GetLength() );
    _exit( 0 );
}

int main( int argc, char ** argv )
{
    static FuzzEnvironment env;
    if ( argc < 3 ) { return 1; }
    // Every BFF declares Settings: fbuild always stores a $$Settings$$ node (NodeGraph::ParseFromRoot
    // creates a default one), and NodeGraph::Load dereferences it unchecked.
    SaveGraph( argv[ 1 ], "empty.fdb", "Settings {}\n" );
    SaveGraph( argv[ 1 ], "alias.fdb",
               "Settings {}\n"
               "Alias( 'a' ) { .Targets = { 'x.txt', 'y.txt' } }\n"
               "Alias( 'all' ) { .Targets = { 'a' } }\n" );
    SaveGraph( argv[ 1 ], "copy.fdb",
               ".Env = { 'A=1' }\nSettings { .Environment = .Env }\n"
               "Copy( 'c' ) { .Source = 'in.txt' .Dest = 'out/in.txt' }\n"
               "TextFile( 't' ) { .TextFileOutput = 'out/t.txt' .TextFileInputStrings = { 'hello' } }\n"
               "RemoveDir( 'r' ) { .RemovePaths = 'out/' }\n"
               "Exec( 'e' ) { .ExecExecutable = '/bin/true' .ExecOutput = 'out/e.txt' .ExecInput = 'in.txt' }\n"
               "Alias( 'all' ) { .Targets = { 'c', 't', 'r', 'e' } }\n" );

    const char * text = "#include \"a.cpp\"\r\n#include \"b.cpp\"\r\n#include \"b.cpp\"\r\nhello hello hello hello hello\n";
    const size_t n = strlen( text );
    { Compressor c; c.Compress( text, n ); WriteFile( argv[ 2 ], "lz4.bin", c.GetResult(), c.GetResultSize() ); }
    { Compressor c; c.CompressZstd( text, n ); WriteFile( argv[ 2 ], "zstd.bin", c.GetResult(), c.GetResultSize() ); }
    { Compressor c; c.Compress( "ab", 2 ); WriteFile( argv[ 2 ], "lz4_small.bin", c.GetResult(), c.GetResultSize() ); }
    {
        WriteFile( ".", "seed_a.txt", text, n );
        WriteFile( ".", "seed_b.txt", "second file\n", 12 );
        Array<AString> files; files.EmplaceBack( "seed_a.txt" ); files.EmplaceBack( "seed_b.txt" );
        for ( int z = 0; z < 2; ++z )
        {
            MultiBuffer mb;
            if ( !mb.CreateFromFiles( files ) ) { fprintf( stderr, "multibuffer failed\n" ); return 1; }
            mb.Compress( 1, z == 1 );
            WriteFile( argv[ 2 ], z ? "multibuffer_zstd.bin" : "multibuffer_lz4.bin", mb.GetData(), (size_t)mb.GetDataSize() );
        }
    }
    return 0;
}
