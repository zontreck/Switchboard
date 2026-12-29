namespace switchboard.Proxying;

/// <summary>
/// Makes work on the same thing happen in order, while other things go on. Different ones rarely share a lock.
/// </summary>
public class KeyedLocks
{
    private readonly SemaphoreSlim[] _locks = [.. Enumerable.Range(0, 1024).Select(_ => new SemaphoreSlim(1, 1))];

    public async Task<IDisposable> Enter(ulong key)
    {
        // The low bits of Discord's IDs are a counter that is mostly zero.
        var one = _locks[(key ^ (key >> 22)) % (ulong)_locks.Length];
        await one.WaitAsync();
        return new Release(one);
    }

    private sealed class Release(SemaphoreSlim one) : IDisposable
    {
        private int _done;

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _done, 1) == 0) one.Release();
        }
    }
}
