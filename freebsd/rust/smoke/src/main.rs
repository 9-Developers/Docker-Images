unsafe extern "C" {
    fn answer() -> i32;
}

fn main() {
    assert_eq!(unsafe { answer() }, 42);
    let handle = std::thread::spawn(|| String::from("rust smoke ok"));
    println!("{}", handle.join().unwrap());
}
