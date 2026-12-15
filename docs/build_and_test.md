## 1.Clone RDASApp
If running on Orion/Hercules/Gaea, you will need to run `module load git-lfs` before cloning. 
```
git clone --recurse-submodules https://github.com/NOAA-EMC/RDASApp.git
```
## 2.Build RDASApp
```
    cd RDASApp
    ./build.sh
```
Run `./build.sh -h` to learn more about command line options supported by build.sh

On Ursa and WCOSS2, `./build.sh -a $account` runs the compile step (`make`) as a batch job on one compute node, which is much faster than building on a login node.
Configuring still happens on the login node because compute nodes have no internet access.
The job uses 64 cores by default (change with `-j`); `BUILD_QUEUE` and `BUILD_WALLTIME` override the queue/QOS (`batch` on Ursa, `dev` on WCOSS2) and the 1.5 h walltime.
On other machines `-a` falls back to a login-node build.

## 3. RRFS CTest
```
    ush/run_rrfs_tests.sh $account
```
Where `$account` is your valid slurm resource account (e.g., `fv3-cam`, `da-cpu`, `wrfruc`, `rtrr`, `nrtrr`, etc.).   
- To run ctest mannualy without using the above bash script, follow these two steps first:  
`source ush/load_rdas.sh`    
`export SLURM_ACCOUNT=$account`
