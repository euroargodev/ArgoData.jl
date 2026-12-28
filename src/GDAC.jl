
module GDAC

using NCDatasets, CSV, DataFrames, FTPClient, Downloads, Printf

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
    isfile(index_file) || error("GDAC index file not found : $(index_file)")
    floats=Set{Tuple{String,String}}()
    rows=try
        CSV.Rows(index_file; comment="#", select=["file"], types=Dict("file"=>String), validate=false)
    catch e
        error("could not read a `file` column from GDAC index file $(index_file) : $(sprint(showerror,e))")
    end
    for (i,row) in enumerate(rows)
        path=row.file
        ismissing(path) && error("missing `file` entry in data row $(i) of $(index_file)")
        parts=split(path,'/')
        if length(parts)<3||isempty(parts[1])||isempty(parts[2])||!all(isdigit,parts[2])
            error("malformed `file` entry in data row $(i) of $(index_file) : \"$(path)\"")
        end
        push!(floats,(String(parts[1]),String(parts[2])))
    end
    return floats
end

"""
    float_inventory(prof_index,sprof_index,bprof_index; csv_file=nothing)

Derive which data types are available for each float from three local GDAC index files
(see [`index_floats`](@ref)): the core profile index (`prof`), the synthetic profile
index (`sprof`) and the B-profile index (`bprof`). Files can be plain text or `.gz`.

Returns a `DataFrame` with one row per `(folder,wmo)` found in at least one of the indexes,
sorted by `folder` and then numerically by `wmo`, and with columns:

- `folder` : DAC directory (`String`), e.g. `"meds"`
- `wmo` : WMO float number (`String`), e.g. `"4902749"`
- `prof`, `sprof`, `bprof` : `Bool`, `true` if the float has a record in the corresponding index

The flags only say that the float appears in an index; the aggregate NetCDF files themselves
are not checked. If `csv_file` is provided then the table is also written to that path.
Note that `wmo` should be read back as a string, e.g.
`CSV.read(csv_file,DataFrame;types=Dict(:wmo=>String))`.
"""
function float_inventory(prof_index::String,sprof_index::String,bprof_index::String;
        csv_file::Union{String,Nothing}=nothing)
    prof=index_floats(prof_index)
    sprof=index_floats(sprof_index)
    bprof=index_floats(bprof_index)

    floats=sort!(collect(union(prof,sprof,bprof)),by=x->(x[1],parse(Int,x[2])))
    df=DataFrame(
        "folder" => String[x[1] for x in floats],
        "wmo" => String[x[2] for x in floats],
        "prof" => Bool[x in prof for x in floats],
        "sprof" => Bool[x in sprof for x in floats],
        "bprof" => Bool[x in bprof for x in floats])

    isnothing(csv_file) || CSV.write(csv_file,df)
    return df
end

"""
    float_inventory(; root="https://data-argo.ifremer.fr/", csv_file=nothing)

Download the three GDAC profile index files from `root` (compressed versions of
`ar_index_global_prof.txt`, `argo_synthetic-profile_index.txt`, `argo_bio-profile_index.txt`)
into a temporary folder, and then call `float_inventory` on them. The downloaded files are
deleted afterwards. The index files are large (the first one is typically 100 MB or more).

```
using ArgoData
inventory=GDAC.float_inventory(csv_file=joinpath(tempdir(),"Argo_float_inventory.csv"))
```
"""
function float_inventory(;root::String="https://data-argo.ifremer.fr/",
        csv_file::Union{String,Nothing}=nothing)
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
        float_inventory(files...;csv_file=csv_file)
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
