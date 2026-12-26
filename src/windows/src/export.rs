use std::{
    fs,
    io::{self, Write},
    path::{Path, PathBuf},
};

// Resolve symlinks so a new export is published in the target directory.
fn resolve_export_target(mut output: PathBuf) -> io::Result<PathBuf> {
    for _ in 0..40 {
        match fs::symlink_metadata(&output) {
            Ok(metadata) if metadata.file_type().is_symlink() => {
                match dunce::canonicalize(&output) {
                    Ok(target) => return Ok(target),
                    Err(error) if error.kind() == io::ErrorKind::NotFound => {
                        // A dangling link can still name a file to create.
                        let parent = output
                            .parent()
                            .filter(|p| !p.as_os_str().is_empty())
                            .unwrap_or(Path::new("."));
                        output = dunce::canonicalize(parent)?.join(fs::read_link(&output)?);
                    }
                    Err(error) => return Err(error),
                }
            }
            Ok(_) => return Ok(output),
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(output),
            Err(error) => return Err(error),
        }
    }
    Err(io::Error::other("too many symbolic links in output path"))
}

pub(super) fn export_html(output: PathBuf, input: Option<fs::File>, html: &[u8]) -> io::Result<()> {
    let output = resolve_export_target(output)?;
    let parent = output
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or(Path::new("."));
    fs::create_dir_all(parent)?;

    match fs::OpenOptions::new().write(true).open(&output) {
        Ok(file) => {
            // Keep the existing file's Windows security descriptor. Check the
            // opened file before writing, including hard links to the source.
            let mut destination = same_file::Handle::from_file(file)?;
            if let Some(input) = input {
                if same_file::Handle::from_file(input)? == destination {
                    return Err(io::Error::other(
                        "output would overwrite the input document",
                    ));
                }
            }
            let file = destination.as_file_mut();
            // Prevent overlapping writes while allowing compatible open handles.
            file.try_lock()?;
            // Truncate before writing so an interrupted export leaves no stale suffix.
            file.set_len(0)?;
            file.write_all(html)
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            let mut temp = tempfile::NamedTempFile::new_in(parent)?;
            temp.write_all(html)?;
            // A file created concurrently may have its own access controls.
            // Dropping the persist error also cleans up the temporary file.
            temp.persist_noclobber(output)
                .map(|_| ())
                .map_err(|failure| failure.error)
        }
        Err(error) => Err(error),
    }
}
