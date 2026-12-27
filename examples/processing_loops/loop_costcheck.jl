
using Distributed

@everywhere begin
    
    using DataFrames, CSV, Glob, NCDatasets, Statistics

    path="/tmp/Argo_MITprof_files/MITprof/"
    list=glob("*.nc",path)

    path_output="/tmp/Argo_MITprof_files/MITprof_cost/"
    isdir(path_output) ? nothing : mkdir(path_output)
    
    function check_cost(fil; doPrint=false)
        ds=Dataset(fil)

        costT=ds["prof_Tweight"].* ((ds["prof_T"]-ds["prof_Testim"]).^2)
        ii=findall( ((!ismissing).(costT)).+(ds["prof_Tweight"].>0).>1 )
        jT=(isempty(ii) ? NaN : mean(costT[ii]))
        doPrint ? println("mean T cost = $(jT) ") : nothing

        costS=ds["prof_Sweight"].* ((ds["prof_S"]-ds["prof_Sestim"]).^2)
        ii=findall( ((!ismissing).(costS)).+(ds["prof_Sweight"].>0).>1 );
        jS=(isempty(ii) ? NaN : mean(costS[ii]))
        doPrint ? println("mean S cost = $(jS) ") : nothing

        close(ds)
        
        ismissing(jT) ? jT=NaN : nothing
        ismissing(jS) ? jS=NaN : nothing

        return DataFrame(jT=jT,jS=jS,file=basename(fil))
    end
    
    n_to_do=length(list)
    n_per_worker=Int(ceil(n_to_do/nworkers()))
    #n_per_worker=min(3,n_per_worker)    
end

@sync @distributed for m in 1:nworkers()
    ii=collect((m-1)*n_per_worker+1:min(n_to_do,m*n_per_worker))
#begin
#   ii=collect(1:1000:20000); m=0
    c=DataFrame(jT=Float32[], jS=Float32[],file=String[])
    println("$(ii[1]) to $(ii[end])")
    [append!(c,check_cost(fil,doPrint=false)) for fil in list[ii]]
    f=joinpath(path_output,"MITprof_cost_p$(m).csv")
    CSV.write(f,c)    
end
