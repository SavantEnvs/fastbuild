// Fuzz the worker-side job deserializer: what Server::Process(MsgJob) does with a job payload
// received over TCP from an (unauthenticated) client: Job(IOStream&) -> Node::LoadRemote.
#include "FuzzCommon.h"
#include "Tools/FBuild/FBuildCore/WorkerPool/Job.h"
#include "Core/FileIO/ConstMemoryStream.h"
#include "Core/Mem/Mem.h"
#include <stdint.h>
#include <stddef.h>

extern "C" int LLVMFuzzerTestOneInput( const uint8_t * data, size_t size )
{
    static FuzzEnvironment env;
    ConstMemoryStream ms( data, size );
    Job * job = FNEW( Job( ms ) );
    FDELETE job; // non-local job: deletes its deserialized node too (as the worker does)
    return 0;
}
