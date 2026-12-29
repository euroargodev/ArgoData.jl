
module GDAC

using NCDatasets, CSV, DataFrames, FTPClient, Downloads, Printf, Dates

"""
    grey_list(fil::String)

Read "ar_greylist.txt" file into a DataFrame.
"""
function grey_list(fil::String)
    try
        DataFrame(CSV.File(fil))
    catch e
        @warn "file not found : $(fil)"
        DataFrame()
    end
end

"""
    grey_list()

Download "ar_greylist.txt" from GDAC and read file into a DataFrame.
"""
function grey_list()
    try
        Downloads.download("https://data-argo.ifremer.fr/ar_greylist.txt",joinpath(tempdir(),"ar_greylist.txt"))
    catch e
        @warn "file not downloaded : ar_greylist.txt"
    end
    grey_list(joinpath(tempdir(),"ar_greylist.txt"))        
end

"""
    files_list()

Get list of Argo float files from Ifremer GDAC server     
<ftp://ftp.ifremer.fr/ifremer/argo/dac/>

```
using ArgoData
files_list=GDAC.files_list()
```
"""
function files_list()
    ftp=FTP("ftp://ftp.ifremer.fr/ifremer/argo/dac/")

    files_list=DataFrame("folder" => [],"wmo" => [])
    list_folders=readdir(ftp)

    for pth in list_folders
        cd(ftp,pth)
        tmp=readdir(ftp)
        [append!(files_list,DataFrame("folder" => pth,"wmo" => parse(Int,x))) for x in tmp]
        cd(ftp,"..")
    end
    files_list
end

"""
    files_list(fil::String)

Get list of Argo float files from csv file with columns two columns -- `folder` and `wmo`.

```
using ArgoData
fil="https://raw.githubusercontent.com/euroargodev/ArgoData.jl/gh-pages/dev/Argo_float_files.csv"
files_list=GDAC.files_list(fil)
```
"""
function files_list(fil::String)
    if isfile(fil)
        DataFrame(CSV.File(fil))
    else
        DataFrame(CSV.File(Downloads.download(fil)))
    end
end

"""
    download_file(file::DataFrameRow,suff="prof",ftp=missing)

Get `folder` and `wmo` from data frame row and them call `download_file`.

```
using ArgoData
files_list=GDAC.files_list()
file=GDAC.download_file(files_list[10000,:])
```    
"""
download_file(file::DataFrameRow,suff="prof",ftp=missing) = download_file(file.folder,file.wmo,suff,ftp)

"""
    download_file(folder::String,wmo::Int,suff="prof",ftp="https://data-argo.ifremer.fr/dac/")

Download Argo file from the GDAC server (`<https://data-argo.ifremer.fr/dac/>` by default)
to a temporary folder (`joinpath(tempdir(),"Argo_DAC_files")`)

The file name is given by `folder` and `wmo`.
For example, `13857_prof.nc` for `wmo=13857` is from the `aoml` folder. 

The default for `suff` is `"prof"` which means we'll download the file that contains the profile data. 
Other possible choices are `"meta"`, `"Rtraj"`, `"tech"`. 

If the `ftp` argument is omitted or `isa(ftp,String)` then `Downloads.download` is used. 
If, alternatively, `isa(ftp,FTP)` then `FTPClient.download` is used.

Example :

```
using ArgoData
GDAC.download_file("aoml",13857)

#or:
ftp="ftp://usgodae.org/pub/outgoing/argo/dac/"
#ftp="ftp://ftp.ifremer.fr/ifremer/argo/dac/"
GDAC.download_file("aoml",13857,"meta",ftp)
```
"""
function download_file(folder::String,wmo::Int,suff="prof",ftp="https://data-argo.ifremer.fr/dac/")
    path=joinpath(tempdir(),"Argo_DAC_files")
    !isdir(path) ? mkdir(path) : nothing
    path=joinpath(path,folder)
    !isdir(path) ? mkdir(path) : nothing
    path=joinpath(path,string(wmo))
    !isdir(path) ? mkdir(path) : nothing

    if ismissing(ftp)||isa(ftp,String)
        fil_out=joinpath(path,string(wmo)*"_"*suff*".nc")
        fil_in=ftp*folder*"/"*string(wmo)*"/"*string(wmo)*"_"*suff*".nc"
        try
            Downloads.download(fil_in, fil_out)
        catch
            fil_err=fil_out*"_failed"
            run(`touch $(fil_err)`)
        end
    else
        fil_out=path*"/"*string(wmo)*"_"*suff*".nc"
        fil_in=folder*"/"*string(wmo)*"/"*string(wmo)*"_"*suff*".nc"
        FTPClient.download(ftp,fil_in, fil_out)
    end
    
    return fil_out
end

"""
    index_floats(index_file::String)

Read a GDAC profile index file (plain text or `.gz`) and return the set of floats that
it mentions, as a `Set` of `(folder,wmo)` tuples of `String`s (e.g., `("meds","4902749")`).

Comment lines (starting with `#`) are skipped and the header line gives the column names.
Only the `file` column is read, e.g. `meds/4902749/profiles/R4902749_001.nc`, from which
the DAC folder and the WMO number are the first two path components.
An error is thrown if the file has no `file` column or if a path is malformed.
"""
function index_floats(index_file::String)
    floats=Set{Tuple{String,String}}()
    for (i,row) in enumerate(index_rows(index_file,String[]))
        push!(floats,float_key(row.file,i,index_file))
    end
    return floats
end

#open an index file as streaming rows, reading only the `file` column and the columns in `extra`
function index_rows(index_file::String,extra::Vector{String})
    isfile(index_file) || error("GDAC index file not found : $(index_file)")
    cols=["file";extra]
    try
        CSV.Rows(index_file; comment="#", select=cols, types=Dict(c=>String for c in cols), validate=false)
    catch e
        error("could not read column(s) $(join(cols,", ")) from GDAC index file $(index_file) : $(sprint(showerror,e))")
    end
end

#`(folder,wmo)` from a `file` entry such as `meds/4902749/profiles/R4902749_001.nc`
function float_key(path,i::Int,index_file::String)
    ismissing(path) && error("missing `file` entry in data row $(i) of $(index_file)")
    parts=split(path,'/')
    if length(parts)<3||isempty(parts[1])||isempty(parts[2])||!all(isdigit,parts[2])
        error("malformed `file` entry in data row $(i) of $(index_file) : \"$(path)\"")
    end
    return (String(parts[1]),String(parts[2]))
end

#true for a `YYYYMMDDHHMMSS` string that is a plausible date (index dates can be empty or fill values)
function valid_date14(s)
    ismissing(s)||length(s)!=14||!all(isdigit,s) ? false :
        (1<=parse(Int,s[5:6])<=12 && 1<=parse(Int,s[7:8])<=31 && parse(Int,s[9:10])<24 &&
         parse(Int,s[11:12])<60 && parse(Int,s[13:14])<60)
end

mutable struct FloatSummary
    n::Int
    date_min::String
    date_max::String
    parameters::Set{String}
end
FloatSummary()=FloatSummary(0,"","",Set{String}())

"""
    index_summary(index_file::String; dates=false, parameters=false)

Read a GDAC profile index file (plain text or `.gz`) and return a `Dict` that maps each
`(folder,wmo)` to a `FloatSummary` (one pass, streaming; memory scales with the number of floats).

- `n` : number of profile records (rows) of that float
- `date_min`, `date_max` : earliest and latest `date` (`YYYYMMDDHHMMSS` strings), if `dates=true`
- `parameters` : union of the names in the `parameters` column, if `parameters=true`
  (only the synthetic and B-profile indexes have this column)

Empty or implausible dates are ignored (they still count in `n`).
"""
function index_summary(index_file::String; dates::Bool=false, parameters::Bool=false)
    extra=String[]
    dates ? push!(extra,"date") : nothing
    parameters ? push!(extra,"parameters") : nothing
    out=Dict{Tuple{String,String},FloatSummary}()
    for (i,row) in enumerate(index_rows(index_file,extra))
        s=get!(FloatSummary,out,float_key(row.file,i,index_file))
        s.n+=1
        if dates
            d=row.date
            if valid_date14(d)
                (isempty(s.date_min)||d<s.date_min) ? s.date_min=String(d) : nothing
                (isempty(s.date_max)||d>s.date_max) ? s.date_max=String(d) : nothing
            end
        end
        if parameters&&!ismissing(row.parameters)
            union!(s.parameters,String.(split(row.parameters)))
        end
    end
    return out
end

"""
    float_inventory(prof_index,sprof_index,bprof_index; csv_file=nothing, details=false)

Derive which data types are available for each float from three local GDAC index files
(see [`index_floats`](@ref)): the core profile index (`prof`), the synthetic profile
index (`sprof`) and the B-profile index (`bprof`). Files can be plain text or `.gz`.

Returns a `DataFrame` with one row per `(folder,wmo)` found in at least one of the indexes,
sorted by `folder` and then numerically by `wmo`, and with columns:

- `folder` : DAC directory (`String`), e.g. `"meds"`
- `wmo` : WMO float number (`String`), e.g. `"4902749"`
- `prof`, `sprof`, `bprof` : `Bool`, `true` if the float has a record in the corresponding index

With `details=true` these columns are added (see [`index_summary`](@ref)):

- `nprof`, `nsprof`, `nbprof` : `Int`, number of profile records in each index (`0` if none)
- `date_min`, `date_max` : earliest and latest profile date in the core index (`DateTime`, `missing` if none)
- `sprof_params`, `bprof_params` : `String`, sorted union of parameter names in the synthetic and
  B-profile indexes, separated by spaces (e.g. `"DOXY PRES PSAL TEMP"`; empty if none)

The flags only say that the float appears in an index; the aggregate NetCDF files themselves
are not checked. If `csv_file` is provided then the table is also written to that path.
Note that `wmo` should be read back as a string, e.g.
`CSV.read(csv_file,DataFrame;types=Dict(:wmo=>String))`.
"""
function float_inventory(prof_index::String,sprof_index::String,bprof_index::String;
        csv_file::Union{String,Nothing}=nothing, details::Bool=false)
    if details
        prof=index_summary(prof_index,dates=true)
        sprof=index_summary(sprof_index,parameters=true)
        bprof=index_summary(bprof_index,parameters=true)
        floats=sort!(collect(union(keys(prof),keys(sprof),keys(bprof))),by=x->(x[1],parse(Int,x[2])))
    else
        prof=index_floats(prof_index)
        sprof=index_floats(sprof_index)
        bprof=index_floats(bprof_index)
        floats=sort!(collect(union(prof,sprof,bprof)),by=x->(x[1],parse(Int,x[2])))
    end

    has(d::Set,x)=x in d
    has(d::Dict,x)=haskey(d,x)
    df=DataFrame(
        "folder" => String[x[1] for x in floats],
        "wmo" => String[x[2] for x in floats],
        "prof" => Bool[has(prof,x) for x in floats],
        "sprof" => Bool[has(sprof,x) for x in floats],
        "bprof" => Bool[has(bprof,x) for x in floats])

    if details
        nrec(d,x)=haskey(d,x) ? d[x].n : 0
        params(d,x)=haskey(d,x) ? join(sort!(collect(d[x].parameters))," ") : ""
        todate(d,x)=(haskey(d,x)&&!isempty(d[x].date_min)) ? (d[x].date_min,d[x].date_max) : (missing,missing)
        fmt=Dates.dateformat"yyyymmddHHMMSS"
        dt(s)=ismissing(s) ? missing : Dates.DateTime(s,fmt)
        dates=[todate(prof,x) for x in floats]
        df.nprof=Int[nrec(prof,x) for x in floats]
        df.nsprof=Int[nrec(sprof,x) for x in floats]
        df.nbprof=Int[nrec(bprof,x) for x in floats]
        df.date_min=Union{Missing,Dates.DateTime}[dt(d[1]) for d in dates]
        df.date_max=Union{Missing,Dates.DateTime}[dt(d[2]) for d in dates]
        df.sprof_params=String[params(sprof,x) for x in floats]
        df.bprof_params=String[params(bprof,x) for x in floats]
    end

    isnothing(csv_file) || CSV.write(csv_file,df)
    return df
end

"""
    float_inventory(; root="https://data-argo.ifremer.fr/", csv_file=nothing, details=false)

Download the three GDAC profile index files from `root` (compressed versions of
`ar_index_global_prof.txt`, `argo_synthetic-profile_index.txt`, `argo_bio-profile_index.txt`)
into a temporary folder, and then call `float_inventory` on them (`csv_file` and `details`
are passed on). The downloaded files are
deleted afterwards. The index files are large (the first one is typically 100 MB or more).

```
using ArgoData
inventory=GDAC.float_inventory(csv_file=joinpath(tempdir(),"Argo_float_inventory.csv"))
```
"""
function float_inventory(;root::String="https://data-argo.ifremer.fr/",
        csv_file::Union{String,Nothing}=nothing, details::Bool=false)
    names=("ar_index_global_prof.txt.gz","argo_synthetic-profile_index.txt.gz","argo_bio-profile_index.txt.gz")
    root=endswith(root,"/") ? root : root*"/"
    mktempdir() do dir
        files=map(names) do name
            fil=joinpath(dir,name)
            try
                Downloads.download(root*name,fil)
            catch e
                error("could not download $(root*name) : $(sprint(showerror,e))")
            end
            fil
        end
        float_inventory(files...;csv_file=csv_file,details=details)
    end
end

"""
    wget_geo(b::String,y::Int,m::Int)

Download, using wget, Argo data files for one regional domain (b), year (y), and
month (m) from the `GDAC` FTP server (<ftp://ftp.ifremer.fr/ifremer/argo>
or, equivalently, <ftp://usgodae.org/pub/outgoing/argo>).

```
b="atlantic"; yy=2009:2009; mm=8:12;
for y=yy, m=mm;
    println("\$b/\$y/\$m"); GDAC.wget_geo(b,y,m)
end
```
"""

function wget_geo(b::String,y::Int,m::Int)
    yy = @sprintf "%04d" y
    mm = @sprintf "%02d" m
    c=`wget --quiet -r ftp://ftp.ifremer.fr/ifremer/argo/geo/"$b"_ocean/$yy/$mm`
    run(c)
end

end
