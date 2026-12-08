// Shared fuzzing environment for the FASTBuild harnesses (mirrors upstream BFFFuzzer/Main.cpp):
// one static FBuild singleton (required by parser/graph/node code) with all output silenced.
// Kept across inputs on purpose: the FBuild instance is not modified by the APIs fuzzed here
// (stream deserializers / parsers), so each input's result depends only on that input.
#pragma once
#include "Tools/FBuild/FBuildCore/FBuild.h"
#include "Core/Tracing/Tracing.h"

inline bool FuzzAlwaysFalse( const char * ) { return false; }

class FuzzEnvironment
{
public:
    FuzzEnvironment() { Tracing::AddCallbackOutput( FuzzAlwaysFalse ); }
    ~FuzzEnvironment() { Tracing::RemoveCallbackOutput( FuzzAlwaysFalse ); }
    FBuild fbuild;
};
