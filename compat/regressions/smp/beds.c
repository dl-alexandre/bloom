/* I9. Build this file by itself with -pthread. Check the last sleep slot
 * without starting two thousand threads. */
#include "../../../vm/nif/schedulers.c"

void vm_scheduler(uint64_t seat, uint64_t number) { (void)seat; (void)number; }

int main(void)
{
    const uint32_t last = 2 * 1024 + 10;
    if (last >= sizeof beds / sizeof *beds) return 1;
    vm_nif_rouse(last);
    return vm_nif_sleep(last, 0) == 1 ? 0 : 1;
}
